#include "viewer_scene.h"
#include "viewer_scene_store.h"

#include <limits.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#if HAVE_WIN32_DESKTOP
#include <windows.h>
#endif

#include "common/common.h"
#include "common/global.h"
#include "misc/json.h"
#include "misc/node.h"
#include "options/options.h"
#include "options/m_config_core.h"
#include "options/m_config.h"
#include "osdep/threads.h"
#include "sub/osd.h"
#include "video/img_format.h"
#include "video/mp_image.h"
#include "video/out/bitmap_packer.h"
#include "video/out/gpu/video.h"
#include "mpv/client.h"
extern const struct m_sub_options gl_next_conf;

struct viewer_scene_context {
    mp_mutex lock;
    atomic_int refs;
    bool enabled, closed, presenter_supported;
    ps_store *store;
    ps_target target;
    uint64_t applied_revision, next_fence;
    uint64_t owner_id, owner_epoch;
    bool window_owner, window_drawable, window_shown;
    struct scene_payload *parts[16];
    char *part_names[16];
    ps_scene_desc part_desc[16];
    bool part_ready[16];
    int num_parts;
    uint64_t part_revision;
    struct { int64_t id; struct mp_image *image; } uploads[128];
    int64_t upload_serial;
    size_t upload_bytes;
    struct m_config_cache *window_options;
    struct m_config_cache *render_options[3];
    uint64_t render_epoch;
    uint64_t presented_frames, presented_render_epoch, presented_render_changes;
};

struct scene_payload {
    atomic_int refs;
    struct osd_external_ass *ass;
    int num_ass;
    struct sub_bitmaps bitmaps;
};

struct viewer_scene_frame {
    struct viewer_scene_context *ctx;
    ps_frame *frame;
    uint64_t fence;
    uint64_t render_epoch;
};

static void payload_retain(void *ptr)
{
    atomic_fetch_add(&((struct scene_payload *)ptr)->refs, 1);
}

static void payload_release(void *ptr)
{
    struct scene_payload *p = ptr;
    if (atomic_fetch_sub(&p->refs, 1) == 1)
        talloc_free(p);
}

static void context_release(struct viewer_scene_context *ctx)
{
    if (atomic_fetch_sub(&ctx->refs, 1) != 1) return;
    if (ctx->store) ps_store_release(ctx->store);
    for (int i = 0; i < ctx->num_parts; i++)
        if (ctx->parts[i]) payload_release(ctx->parts[i]);
    for (int i = 0; i < 128; i++)
        talloc_free(ctx->uploads[i].image);
    mp_mutex_destroy(&ctx->lock);
    talloc_free(ctx);
}

void viewer_scene_init(struct mpv_global *global, struct osd_state *osd)
{
    (void)osd;
    struct viewer_scene_context *ctx = talloc_zero(NULL, struct viewer_scene_context);
    ctx->refs = 1;
    ctx->window_options = m_config_cache_alloc(ctx, global, &vo_sub_opts);
    ctx->render_options[0] = m_config_cache_alloc(ctx, global, &vo_sub_opts);
    ctx->render_options[1] = m_config_cache_alloc(ctx, global, &gl_video_conf);
    ctx->render_options[2] = m_config_cache_alloc(ctx, global, &gl_next_conf);
    ctx->render_epoch = 1;
    struct mp_vo_opts *opts = ctx->window_options->opts;
    ctx->enabled = opts->viewer_scenes;
    ctx->target = (ps_target){.window_epoch=1, .content_epoch=1,
                             .dpi=96, .required_components=3};
    mp_mutex_init(&ctx->lock);
    global->viewer_scene = ctx;
}

void viewer_scene_close(struct mpv_global *global)
{
    struct viewer_scene_context *ctx = global->viewer_scene;
    if (!ctx) return;
    mp_mutex_lock(&ctx->lock);
    ctx->closed = true;
    if (ctx->store) ps_store_close(ctx->store);
    mp_mutex_unlock(&ctx->lock);
}

void viewer_scene_destroy(struct mpv_global *global)
{
    struct viewer_scene_context *ctx = global->viewer_scene;
    if (!ctx) return;
    viewer_scene_close(global);
    global->viewer_scene = NULL;
    /* osd teardown runs after VO users stop; remaining token retirements are
     * serialized by the adapter before its final owner release. */
    context_release(ctx);
}

bool viewer_scene_enabled(struct mpv_global *global)
{
    struct viewer_scene_context *ctx = global->viewer_scene;
    if (!ctx) return false;
    mp_mutex_lock(&ctx->lock);
    m_config_cache_update(ctx->window_options);
    ctx->enabled |= ((struct mp_vo_opts *)ctx->window_options->opts)->viewer_scenes;
    bool value = ctx->enabled;
    mp_mutex_unlock(&ctx->lock);
    return value;
}

bool viewer_scene_enable(struct mpv_global *global, bool enabled)
{
    struct viewer_scene_context *ctx = global->viewer_scene;
    if (!ctx) return false;
    mp_mutex_lock(&ctx->lock);
    bool ok = !ctx->closed && (!enabled || ctx->presenter_supported);
    if (ok) ctx->enabled = enabled;
    mp_mutex_unlock(&ctx->lock);
    return ok;
}

static bool set_target_locked(struct viewer_scene_context *ctx, ps_target target)
{
    if (ctx->closed || !target.width || !target.height) return false;
    if (target.window_epoch < ctx->target.window_epoch ||
        target.content_epoch < ctx->target.content_epoch) return false;
    if (!ctx->store) {
        ctx->store = ps_store_create(&target);
        if (!ctx->store) return false;
    } else if (ps_store_set_target(ctx->store, &target) != PS_OK) {
        return false;
    }
    if (target.window_epoch != ctx->target.window_epoch ||
        target.content_epoch != ctx->target.content_epoch) ctx->applied_revision = 0;
    ctx->target = target;
    return true;
}

bool viewer_scene_set_target(struct mpv_global *global,
                             uint64_t window_epoch, uint64_t content_epoch,
                             int width, int height, int dpi)
{
    struct viewer_scene_context *ctx = global->viewer_scene;
    if (!ctx || width <= 0 || height <= 0 || dpi <= 0 ||
        !window_epoch || !content_epoch) return false;
    ps_target target = {window_epoch, content_epoch, width, height, dpi, 3};
    mp_mutex_lock(&ctx->lock);
    bool ok = set_target_locked(ctx, target);
    mp_mutex_unlock(&ctx->lock);
    return ok;
}

uint64_t viewer_scene_new_content(struct mpv_global *global)
{
    struct viewer_scene_context *ctx = global->viewer_scene;
    if (!ctx) return 0;
    mp_mutex_lock(&ctx->lock);
    uint64_t value = 0;
    if (!ctx->closed && ctx->target.content_epoch < UINT64_MAX) {
        ps_target t = ctx->target;
        t.content_epoch++;
        if (!ctx->store || set_target_locked(ctx, t)) {
            ctx->target = t;
            ctx->applied_revision = 0;
            value = t.content_epoch;
        }
    }
    mp_mutex_unlock(&ctx->lock);
    return value;
}

uint64_t viewer_scene_content_epoch(struct mpv_global *global)
{
    struct viewer_scene_context *ctx = global->viewer_scene;
    if (!ctx) return 0;
    mp_mutex_lock(&ctx->lock);
    uint64_t value = ctx->target.content_epoch;
    mp_mutex_unlock(&ctx->lock);
    return value;
}

bool viewer_scene_update_viewport(struct mpv_global *global, int w, int h, int dpi)
{
    struct viewer_scene_context *ctx = global->viewer_scene;
    if (!ctx || w <= 0 || h <= 0 || dpi <= 0) return false;
    mp_mutex_lock(&ctx->lock);
    if (ctx->window_owner) {
        bool matches = ctx->target.width == w && ctx->target.height == h;
        mp_mutex_unlock(&ctx->lock);
        return matches;
    }
    ps_target t = ctx->target;
    bool changed = t.width != w || t.height != h || t.dpi != dpi;
    bool ok = !changed || t.window_epoch < UINT64_MAX;
    if (ok) {
        if (changed) t.window_epoch++;
        t.width = w; t.height = h; t.dpi = dpi;
        ok = set_target_locked(ctx, t);
    }
    mp_mutex_unlock(&ctx->lock);
    return ok;
}

void viewer_scene_device_reset(struct mpv_global *global)
{
    struct viewer_scene_context *ctx = global->viewer_scene;
    if (!ctx) return;
    mp_mutex_lock(&ctx->lock);
    if (!ctx->closed && ctx->target.window_epoch < UINT64_MAX) {
        ps_target t = ctx->target;
        t.window_epoch++;
        if (ctx->store) {
            ps_store_reset_device(ctx->store);
            set_target_locked(ctx, t);
        } else ctx->target = t;
        ctx->applied_revision = 0;
    }
    mp_mutex_unlock(&ctx->lock);
}

void viewer_scene_status(struct mpv_global *global, struct mpv_node *result)
{
    viewer_scene_enabled(global);
    node_init(result, MPV_FORMAT_NODE_MAP, NULL);
    node_map_add_int64(result, "protocol", 1);
    node_map_add_int64(result, "render_epoch", viewer_scene_render_epoch(global));
    node_map_add_flag(result, "atomic-osd", true);
    node_map_add_flag(result, "window-transaction", true);
    node_map_add_string(result, "integration", "win32-d3d11-complete-scenes");
    node_map_add_flag(result, "media-transaction", true);
    /* Options are sampled coherently by the VO. Arbitrary multiple external
     * option commands are not a single shader transaction. */
    node_map_add_flag(result, "shader-transaction", false);
    node_map_add_string(result, "bitmap-transport", "owned-resource-handle");
    node_map_add_string(result, "bitmap-order", "above-ass");
    struct viewer_scene_context *ctx = global->viewer_scene;
    if (!ctx) return;
    mp_mutex_lock(&ctx->lock);
    ps_stats s = ps_store_stats(ctx->store);
    node_map_add_flag(result, "enabled", ctx->enabled);
    node_map_add_flag(result, "presenter-supported", ctx->presenter_supported);
    node_map_add_flag(result, "closed", ctx->closed);
    node_map_add_flag(result, "window-owner", ctx->window_owner);
    node_map_add_int64(result, "window_id", ctx->owner_id);
    node_map_add_flag(result, "window-drawable", ctx->window_drawable);
    node_map_add_flag(result, "window-shown", ctx->window_shown);
    node_map_add_int64(result, "window_epoch", ctx->target.window_epoch);
    node_map_add_int64(result, "content_epoch", ctx->target.content_epoch);
    node_map_add_int64(result, "width", ctx->target.width);
    node_map_add_int64(result, "height", ctx->target.height);
    node_map_add_int64(result, "dpi", ctx->target.dpi);
    node_map_add_int64(result, "queued", s.queued_revision);
    node_map_add_int64(result, "accepted", s.accepted_revision);
    node_map_add_int64(result, "presented", s.presented_revision);
    node_map_add_int64(result, "gpu_frames", s.gpu_frames);
    node_map_add_flag(result, "independent-camera", true);
    node_map_add_int64(result, "presented_frames", ctx->presented_frames);
    node_map_add_int64(result, "presented_render_changes", ctx->presented_render_changes);
    struct mpv_node *parts=node_map_add(result,"producers",MPV_FORMAT_NODE_MAP);
    for (int i=0;i<ctx->num_parts;i++) {
        struct mpv_node *part=node_map_add(parts,ctx->part_names[i],MPV_FORMAT_NODE_MAP);
        node_map_add_int64(part,"window_epoch",ctx->part_desc[i].window_epoch);
        node_map_add_int64(part,"content_epoch",ctx->part_desc[i].content_epoch);
        node_map_add_int64(part,"ass",ctx->parts[i]?ctx->parts[i]->num_ass:0);
        node_map_add_int64(part,"bitmaps",ctx->parts[i]?ctx->parts[i]->bitmaps.num_parts:0);
        node_map_add_flag(part,"root_ready",ctx->part_ready[i]);
    }
    mp_mutex_unlock(&ctx->lock);
}

static int64_t integer(struct mpv_node *map, const char *name, int64_t fallback)
{
    struct mpv_node *n = node_map_get(map, name);
    return n && n->format == MPV_FORMAT_INT64 ? n->u.int64 : fallback;
}

static char *string(struct mpv_node *map, const char *name)
{
    struct mpv_node *n = node_map_get(map, name);
    return n && n->format == MPV_FORMAT_STRING ? n->u.string : NULL;
}

static int hex_value(unsigned char c)
{
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

static struct scene_payload *parse_payload(struct viewer_scene_context *ctx,
                                          struct mpv_node *map)
{
    struct mpv_node *ass = node_map_get(map, "ass");
    struct mpv_node *bitmaps = node_map_get(map, "bitmaps");
    if (!ass || ass->format != MPV_FORMAT_NODE_ARRAY || ass->u.list->num > 128 ||
        !bitmaps || bitmaps->format != MPV_FORMAT_NODE_ARRAY || bitmaps->u.list->num > 64)
        return NULL;
    struct scene_payload *p = talloc_zero(NULL, struct scene_payload);
    p->refs = 1;
    p->num_ass = ass->u.list->num;
    p->ass = talloc_zero_array(p, struct osd_external_ass, p->num_ass);
    size_t text_bytes = 0;
    for (int i = 0; i < p->num_ass; i++) {
        struct mpv_node *item = &ass->u.list->values[i];
        char *data = string(item, "data");
        int64_t w = integer(item, "res_x", -1), h = integer(item, "res_y", -1);
        int64_t z = integer(item, "z", 0);
        if (!data || w < 1 || w > 65536 || h < 1 || h > 65536 || z < INT_MIN || z > INT_MAX)
            goto error;
        text_bytes += strlen(data);
        if (text_bytes > 2 * 1024 * 1024) goto error;
        p->ass[i] = (struct osd_external_ass){.id=i, .format=1,
            .data=talloc_strdup(p, data), .res_x=w, .res_y=h, .z=z};
    }
    p->bitmaps.num_parts = bitmaps->u.list->num;
    p->bitmaps.format = SUBBITMAP_BGRA;
    p->bitmaps.change_id = 1;
    p->bitmaps.parts = talloc_zero_array(p, struct sub_bitmap, p->bitmaps.num_parts);
    if (!p->bitmaps.num_parts) return p;
    struct bitmap_packer *packer = talloc_zero(p, struct bitmap_packer);
    packer->padding = 1; packer->w_max = 8192; packer->h_max = 8192;
    packer_set_size(packer, p->bitmaps.num_parts);
    for (int i = 0; i < p->bitmaps.num_parts; i++) {
        struct mpv_node *item = &bitmaps->u.list->values[i];
        int64_t w = integer(item, "w", 0), h = integer(item, "h", 0);
        int64_t x = integer(item, "x", INT64_MIN), y = integer(item, "y", INT64_MIN);
        int64_t dw = integer(item, "dw", w), dh = integer(item, "dh", h);
        if (w < 1 || w > 8192 || h < 1 || h > 8192 || x < -65536 || x > 65536 ||
            y < -65536 || y > 65536 || dw < 1 || dw > 65536 || dh < 1 || dh > 65536)
            goto error;
        p->bitmaps.parts[i] = (struct sub_bitmap){.x=x,.y=y,.w=w,.h=h,.dw=dw,.dh=dh,
            .bgra={.primaries=PL_COLOR_PRIM_BT_709,.transfer=PL_COLOR_TRC_SRGB}};
        packer->in[i] = (struct pos){w,h};
    }
    if (packer_pack(packer) < 0 || (size_t)packer->w * packer->h * 4 > 64 * 1024 * 1024)
        goto error;
    p->bitmaps.packed = mp_image_alloc(IMGFMT_BGRA, packer->w, packer->h);
    if (!p->bitmaps.packed) goto error;
    talloc_steal(p, p->bitmaps.packed);
    mp_image_clear(p->bitmaps.packed, 0, 0, packer->w, packer->h);
    p->bitmaps.packed_w = packer->w; p->bitmaps.packed_h = packer->h;
    for (int i = 0; i < p->bitmaps.num_parts; i++) {
        struct sub_bitmap *b = &p->bitmaps.parts[i];
        char *data = string(&bitmaps->u.list->values[i], "bgra_hex");
        b->src_x = packer->result[i].x; b->src_y = packer->result[i].y;
        b->stride = p->bitmaps.packed->stride[0];
        b->bitmap = p->bitmaps.packed->planes[0] + (size_t)b->src_y * b->stride + b->src_x * 4;
        int64_t handle = integer(&bitmaps->u.list->values[i], "resource", 0);
        if (handle > 0) {
            struct mp_image *src = NULL;
            mp_mutex_lock(&ctx->lock);
            for (int n = 0; n < 128; n++) {
                if (ctx->uploads[n].id == handle && ctx->uploads[n].image) {
                    src = mp_image_new_ref(ctx->uploads[n].image);
                    break;
                }
            }
            mp_mutex_unlock(&ctx->lock);
            if (!src) goto error;
            if (src->w != b->w || src->h != b->h) {
                talloc_free(src);
                goto error;
            }
            for (int y = 0; y < b->h; y++)
                memcpy((char *)b->bitmap + (size_t)y * b->stride,
                       src->planes[0] + (size_t)y * src->stride[0], b->w * 4);
            talloc_free(src);
            continue;
        }
        if (!data || strlen(data) != (size_t)b->w * b->h * 8) goto error;
        for (int y = 0; y < b->h; y++) {
            unsigned char *row = (unsigned char *)b->bitmap + (size_t)y * b->stride;
            for (int x = 0; x < b->w * 4; x++) {
                int hi = hex_value(*data++), lo = hex_value(*data++);
                if (hi < 0 || lo < 0) goto error;
                row[x] = hi * 16 + lo;
            }
        }
    }
    return p;
error:
    talloc_free(p);
    return NULL;
}

bool viewer_scene_submit_json(struct mpv_global *global, const char *json,
                              struct mpv_node *result)
{
    node_init(result, MPV_FORMAT_NODE_MAP, NULL);
    struct viewer_scene_context *ctx = global->viewer_scene;
    int status = PS_ERR_ARGUMENT;
    if (!ctx || !json || strlen(json) > 140 * 1024 * 1024) goto done;
    void *tmp = talloc_new(NULL);
    char *cursor = (char *)json;
    struct mpv_node node = {0};
    struct scene_payload *payload = NULL;
    if (json_parse(tmp, &node, &cursor, 16) < 0 || node.format != MPV_FORMAT_NODE_MAP)
        goto cleanup;
    json_skip_whitespace(&cursor);
    if (*cursor || integer(&node, "protocol", 0) != 1) goto cleanup;
    int64_t window_epoch = integer(&node, "window_epoch", 0);
    int64_t content_epoch = integer(&node, "content_epoch", 0);
    int64_t revision = integer(&node, "revision", 0);
    int64_t w = integer(&node, "width", 0), h = integer(&node, "height", 0);
    int64_t dpi = integer(&node, "dpi", 0);
    if (window_epoch < 1 || content_epoch < 1 || revision < 1 ||
        w < 1 || w > 65536 || h < 1 || h > 65536 || dpi < 1 || dpi > 9600)
        goto cleanup;
    payload = parse_payload(ctx, &node);
    if (!payload) { status = PS_INCOMPLETE; goto cleanup; }
    ps_scene_desc desc = {window_epoch, content_epoch, revision, w, h, dpi, 3};
    mp_mutex_lock(&ctx->lock);
    if (ctx->closed) status = PS_CLOSED;
    else if (!ctx->enabled || !ctx->store) status = PS_NOT_READY;
    else {
        ps_object_ops ops = {payload_retain, payload_release};
        ps_resource *r = ps_resource_create(ctx->store, content_epoch, payload, ops);
        if (!r) status = PS_NO_MEMORY;
        else {
            ps_resource_mark_ready(r);
            status = ps_store_submit(ctx->store, &desc, &r, 1);
            ps_resource_release(r);
        }
    }
    mp_mutex_unlock(&ctx->lock);
cleanup:
    if (payload) payload_release(payload);
    talloc_free(tmp);
done:
    node_map_add_int64(result, "status", status);
    node_map_add_string(result, "state", status == PS_QUEUED ? "queued" : "rejected");
    return status == PS_QUEUED;
}

struct viewer_scene_frame *viewer_scene_begin(struct mpv_global *global,
                                              struct osd_state *osd,
                                              uint64_t render_epoch)
{
    struct viewer_scene_context *ctx = global->viewer_scene;
    if (!ctx) return NULL;
    uint64_t current_epoch = viewer_scene_render_epoch(global);
    if (render_epoch != current_epoch) return NULL;
    mp_mutex_lock(&ctx->lock);
    struct viewer_scene_frame *out = NULL;
    if (!ctx->enabled || ctx->closed || !ctx->store || ctx->next_fence == UINT64_MAX)
        goto done;
    ps_store_accept_ready(ctx->store);
    ps_frame *frame;
    uint64_t fence = ctx->next_fence + 1;
    if (ps_store_begin_frame(ctx->store, fence, &frame) != PS_OK) goto done;
    ctx->next_fence = fence;
    const ps_scene_desc *desc = ps_frame_desc(frame);
    /* Camera/color changes do not invalidate a complete UI layout. The VO's
     * render-option snapshot is checked above, independently of the immutable
     * window/content scene. Requiring Lua to acknowledge every camera sample
     * starves presentation while uniforms change continuously. */
    if (ctx->applied_revision != desc->revision) {
        ps_resource *r = ps_frame_resource_acquire(frame, 0);
        const struct scene_payload *p = ps_resource_payload(r);
        osd_apply_viewer_scene(osd, ctx, p->ass, p->num_ass, (struct sub_bitmaps *)&p->bitmaps);
        ps_resource_release(r);
        ctx->applied_revision = desc->revision;
    }
    out = talloc(NULL, struct viewer_scene_frame);
    *out = (struct viewer_scene_frame){ctx, frame, fence, render_epoch};
    atomic_fetch_add(&ctx->refs, 1);
done:
    mp_mutex_unlock(&ctx->lock);
    return out;
}

bool viewer_scene_present(struct viewer_scene_frame *frame)
{
    if (!frame) return false;
    mp_mutex_lock(&frame->ctx->lock);
    bool ok = ps_frame_present(frame->frame) == PS_PRESENTED;
    if (ok) {
        frame->ctx->presented_frames++;
        if (frame->ctx->presented_render_epoch != frame->render_epoch) {
            frame->ctx->presented_render_epoch = frame->render_epoch;
            frame->ctx->presented_render_changes++;
        }
    }
    mp_mutex_unlock(&frame->ctx->lock);
    return ok;
}

bool viewer_scene_frame_current(struct viewer_scene_frame *frame)
{
    if (!frame) return false;
    mp_mutex_lock(&frame->ctx->lock);
    bool ok = !frame->ctx->closed && frame->ctx->enabled &&
              ps_frame_check(frame->frame) == PS_OK;
    mp_mutex_unlock(&frame->ctx->lock);
    return ok;
}

void viewer_scene_retire(struct viewer_scene_frame *frame)
{
    if (!frame) return;
    struct viewer_scene_context *ctx = frame->ctx;
    mp_mutex_lock(&ctx->lock);
    ps_frame_complete(frame->frame, frame->fence);
    ps_frame_release(frame->frame);
    mp_mutex_unlock(&ctx->lock);
    talloc_free(frame);
    context_release(ctx);
}

bool viewer_scene_lock_present(struct viewer_scene_frame *frame)
{
    if (!frame) return false;
    mp_mutex_lock(&frame->ctx->lock);
    if (!frame->ctx->closed && frame->ctx->enabled &&
        ps_frame_check(frame->frame)==PS_OK) return true;
    mp_mutex_unlock(&frame->ctx->lock);
    return false;
}
bool viewer_scene_unlock_present(struct viewer_scene_frame *frame, bool submitted)
{
    bool ok=submitted && ps_frame_present(frame->frame)==PS_PRESENTED;
    mp_mutex_unlock(&frame->ctx->lock);
    return ok;
}

void viewer_scene_set_presenter(struct mpv_global *global, bool supported)
{
    struct viewer_scene_context *ctx=global->viewer_scene;
    if (!ctx) return;
    mp_mutex_lock(&ctx->lock);
    ctx->presenter_supported=supported;
    if (!supported) ctx->enabled=false;
    mp_mutex_unlock(&ctx->lock);
}

void viewer_scene_window_observed(struct mpv_global *global, uint64_t owner_id, uint64_t epoch,
                                 int width, int height, int dpi,
                                 bool drawable, bool shown)
{
    struct viewer_scene_context *ctx = global->viewer_scene;
    if (!ctx) return;
    mp_mutex_lock(&ctx->lock);
    if (owner_id < ctx->owner_id) {
        mp_mutex_unlock(&ctx->lock);
        return;
    }
    ctx->window_owner = true;
    ctx->window_drawable = drawable;
    ctx->window_shown = shown;
    if ((ctx->owner_id != owner_id || ctx->owner_epoch != epoch) &&
        ctx->target.window_epoch < UINT64_MAX) {
        ctx->owner_id = owner_id;
        ctx->owner_epoch = epoch;
        ps_target t = ctx->target;
        t.window_epoch++;
        if (width > 0 && height > 0 && dpi > 0) {
            t.width = width; t.height = height; t.dpi = dpi;
            set_target_locked(ctx, t);
        }
    }
    mp_mutex_unlock(&ctx->lock);
}

static bool parse_object(void *tmp, const char *json, struct mpv_node *node)
{
    if (!json || strlen(json) > 140 * 1024 * 1024) return false;
    char *cursor = (char *)json;
    if (json_parse(tmp, node, &cursor, 16) < 0 || node->format != MPV_FORMAT_NODE_MAP)
        return false;
    json_skip_whitespace(&cursor);
    return !*cursor;
}

bool viewer_scene_upload(struct mpv_global *global, const char *json,
                         struct mpv_node *result)
{
    node_init(result, MPV_FORMAT_NODE_MAP, NULL);
    struct viewer_scene_context *ctx = global->viewer_scene;
    if (!ctx) return false;
    void *tmp = talloc_new(NULL);
    struct mpv_node node = {0};
    struct mp_image *image = NULL;
    int64_t handle = 0;
    if (!parse_object(tmp, json, &node)) goto done;
    int64_t w = integer(&node, "w", 0), h = integer(&node, "h", 0);
    int64_t stride = integer(&node, "stride", 0);
    char *pointer = string(&node, "pointer"), *end;
    if (w < 1 || h < 1 || w > 8192 || h > 8192 || w*h*4 > 64*1024*1024 ||
        stride < w*4 || stride > 64*1024*1024 || !pointer || pointer[0] != '&')
        goto done;
    uintptr_t address = strtoull(pointer + 1, &end, 10);
    if (*end || !address || (uint64_t)(h-1)*stride + w*4 > UINTPTR_MAX-address)
        goto done;
    image = mp_image_alloc(IMGFMT_BGRA, w, h);
    if (!image) goto done;
#if HAVE_WIN32_DESKTOP
    for (int y = 0; y < h; y++) {
        SIZE_T read = 0;
        if (!ReadProcessMemory(GetCurrentProcess(), (void *)(address + y*stride),
            image->planes[0] + y*image->stride[0], w*4, &read) || read != w*4)
            goto done;
    }
#else
    goto done;
#endif
    mp_mutex_lock(&ctx->lock);
    if (ctx->enabled && !ctx->closed && ctx->upload_serial < INT64_MAX &&
        ctx->upload_bytes + w*h*4 <= 128*1024*1024) {
        for (int i = 0; i < 128; i++) {
            if (ctx->uploads[i].image) continue;
            handle = ++ctx->upload_serial;
            ctx->uploads[i].id = handle;
            ctx->uploads[i].image = image;
            ctx->upload_bytes += w*h*4;
            image = NULL;
            break;
        }
    }
    mp_mutex_unlock(&ctx->lock);
done:
    talloc_free(image);
    talloc_free(tmp);
    node_map_add_int64(result, "resource", handle);
    return handle > 0;
}

void viewer_scene_release_bitmap(struct mpv_global *global, int64_t handle)
{
    struct viewer_scene_context *ctx = global->viewer_scene;
    if (!ctx || handle <= 0) return;
    mp_mutex_lock(&ctx->lock);
    for (int i = 0; i < 128; i++) {
        struct mp_image *image = ctx->uploads[i].image;
        if (ctx->uploads[i].id != handle || !image) continue;
        ctx->upload_bytes -= (size_t)image->w * image->h * 4;
        talloc_free(image);
        ctx->uploads[i].image = NULL;
        ctx->uploads[i].id = 0;
        break;
    }
    mp_mutex_unlock(&ctx->lock);
}

static bool payload_empty(const struct scene_payload *p)
{
    return !p || (!p->num_ass && !p->bitmaps.num_parts);
}

static struct scene_payload *merge_parts_locked(struct viewer_scene_context *ctx)
{
    int num_ass = 0, num_bitmaps = 0;
    bool image_ui = false, audio_ui = false, root_ready = false;
    for (int i = 0; i < ctx->num_parts; i++) {
        image_ui |= !strcmp(ctx->part_names[i], "viewer_ui");
        audio_ui |= !strcmp(ctx->part_names[i], "viewer_audio");
        bool primary = !strcmp(ctx->part_names[i], "viewer_ui") ||
                       !strcmp(ctx->part_names[i], "viewer_audio");
        root_ready |= primary && ctx->part_ready[i] &&
            ctx->part_desc[i].window_epoch == ctx->target.window_epoch &&
            ctx->part_desc[i].content_epoch == ctx->target.content_epoch;
        struct scene_payload *p = ctx->parts[i];
        if (payload_empty(p)) continue;
        ps_scene_desc d = ctx->part_desc[i];
        if (d.window_epoch != ctx->target.window_epoch ||
            d.content_epoch != ctx->target.content_epoch) return NULL;
        num_ass += p->num_ass;
        num_bitmaps += p->bitmaps.num_parts;
    }
    /* Both mode owners must have explicitly joined, even if one is empty.
     * A fast secondary script cannot show a partially initialized window. */
    if (!image_ui || !audio_ui || !root_ready || num_ass > 512 || num_bitmaps > 128) return NULL;
    struct scene_payload *out = talloc_zero(NULL, struct scene_payload);
    out->refs = 1;
    out->num_ass = num_ass;
    out->ass = talloc_zero_array(out, struct osd_external_ass, num_ass);
    out->bitmaps = (struct sub_bitmaps){.format=SUBBITMAP_BGRA,
                                      .num_parts=num_bitmaps, .change_id=1};
    out->bitmaps.parts = talloc_zero_array(out, struct sub_bitmap, num_bitmaps);
    struct bitmap_packer *packer = talloc_zero(out, struct bitmap_packer);
    packer->padding=1; packer->w_max=8192; packer->h_max=8192;
    packer_set_size(packer, num_bitmaps);
    int a = 0, b = 0;
    for (int i = 0; i < ctx->num_parts; i++) {
        struct scene_payload *p = ctx->parts[i];
        if (!p) continue;
        for (int n = 0; n < p->num_ass; n++, a++) {
            out->ass[a] = p->ass[n];
            out->ass[a].id = a;
            out->ass[a].data = talloc_strdup(out, p->ass[n].data);
        }
        for (int n = 0; n < p->bitmaps.num_parts; n++, b++) {
            out->bitmaps.parts[b] = p->bitmaps.parts[n];
            packer->in[b] = (struct pos){p->bitmaps.parts[n].w, p->bitmaps.parts[n].h};
        }
    }
    if (!num_bitmaps) return out;
    if (packer_pack(packer) < 0 || (size_t)packer->w * packer->h * 4 > 64*1024*1024)
        goto error;
    out->bitmaps.packed = mp_image_alloc(IMGFMT_BGRA, packer->w, packer->h);
    if (!out->bitmaps.packed) goto error;
    talloc_steal(out, out->bitmaps.packed);
    mp_image_clear(out->bitmaps.packed, 0, 0, packer->w, packer->h);
    out->bitmaps.packed_w=packer->w; out->bitmaps.packed_h=packer->h;
    for (int i = 0; i < num_bitmaps; i++) {
        struct sub_bitmap *dst = &out->bitmaps.parts[i];
        void *source = dst->bitmap;
        int stride = dst->stride;
        dst->src_x=packer->result[i].x; dst->src_y=packer->result[i].y;
        dst->stride=out->bitmaps.packed->stride[0];
        dst->bitmap=out->bitmaps.packed->planes[0] +
                    (size_t)dst->src_y*dst->stride + dst->src_x*4;
        for (int y = 0; y < dst->h; y++)
            memcpy((char *)dst->bitmap + (size_t)y*dst->stride,
                   (char *)source + (size_t)y*stride, dst->w*4);
    }
    return out;
error:
    talloc_free(out);
    return NULL;
}

bool viewer_scene_part(struct mpv_global *global, const char *json,
                       struct mpv_node *result)
{
    node_init(result, MPV_FORMAT_NODE_MAP, NULL);
    struct viewer_scene_context *ctx = global->viewer_scene;
    if (!ctx) return false;
    void *tmp = talloc_new(NULL);
    struct mpv_node node = {0};
    struct scene_payload *payload = NULL;
    int status = PS_ERR_ARGUMENT;
    if (!parse_object(tmp, json, &node)) goto done;
    char *producer = string(&node, "producer");
    ps_scene_desc d = {.window_epoch=integer(&node,"window_epoch",0),
        .content_epoch=integer(&node,"content_epoch",0),
        .width=integer(&node,"width",0), .height=integer(&node,"height",0),
        .dpi=integer(&node,"dpi",0), .components=3};
    if (!producer || !*producer || strlen(producer)>80) goto done;
    payload = parse_payload(ctx, &node);
    if (!payload) goto done;
    mp_mutex_lock(&ctx->lock);
    if (!ctx->enabled || ctx->closed || !ctx->store) status = PS_NOT_READY;
    else if (d.window_epoch != ctx->target.window_epoch ||
             d.content_epoch != ctx->target.content_epoch ||
             d.width != ctx->target.width || d.height != ctx->target.height ||
             d.dpi != ctx->target.dpi) status = PS_STALE;
    else {
        int i = 0;
        while (i < ctx->num_parts && strcmp(ctx->part_names[i], producer)) i++;
        if (i == ctx->num_parts && i < 16) {
            ctx->part_names[i] = talloc_strdup(ctx, producer);
            ctx->num_parts++;
        }
        if (i < 16) {
            if (ctx->parts[i]) payload_release(ctx->parts[i]);
            ctx->parts[i]=payload; payload=NULL; ctx->part_desc[i]=d;
            struct mpv_node *ready=node_map_get(&node,"root_ready");
            ctx->part_ready[i]=ready && ready->format==MPV_FORMAT_FLAG && ready->u.flag;
            status=PS_OK;
            struct scene_payload *merged = merge_parts_locked(ctx);
            if (merged && ctx->part_revision < UINT64_MAX) {
                d.revision=++ctx->part_revision;
                ps_object_ops ops={payload_retain,payload_release};
                ps_resource *r=ps_resource_create(ctx->store,d.content_epoch,merged,ops);
                if (r) {
                    ps_resource_mark_ready(r);
                    status=ps_store_submit(ctx->store,&d,&r,1);
                    ps_resource_release(r);
                } else status=PS_NO_MEMORY;
            }
            if (merged) payload_release(merged);
        }
    }
    mp_mutex_unlock(&ctx->lock);
done:
    if (payload) payload_release(payload);
    talloc_free(tmp);
    node_map_add_int64(result,"status",status);
    node_map_add_string(result,"state",status==PS_QUEUED?"queued":status==PS_OK?"staged":"rejected");
    return status==PS_QUEUED || status==PS_OK;
}

uint64_t viewer_scene_render_epoch(struct mpv_global *global)
{
    struct viewer_scene_context *ctx=global->viewer_scene;
    if (!ctx) return 0;
    mp_mutex_lock(&ctx->lock);
    bool changed=false;
    for (int i=0;i<3;i++)
        changed=m_config_cache_update(ctx->render_options[i]) || changed;
    if (changed && ctx->render_epoch<UINT64_MAX) ctx->render_epoch++;
    uint64_t epoch=ctx->render_epoch;
    mp_mutex_unlock(&ctx->lock);
    return epoch;
}
