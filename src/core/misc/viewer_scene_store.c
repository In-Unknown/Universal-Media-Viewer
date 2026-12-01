#include "viewer_scene_store.h"

#include <stdlib.h>
#include <string.h>

typedef struct ps_scene {
    size_t refs, resource_count;
    uint64_t device_epoch;
    ps_scene_desc desc;
    ps_resource **resources;
} ps_scene;

struct ps_store {
    size_t refs, live_resources, gpu_frames;
    int closed;
    ps_target target;
    uint64_t device_epoch, newest_revision, last_issued_fence;
    uint64_t frame_serial, presented_serial, presented_revision;
    ps_scene *queued, *accepted;
};

struct ps_resource {
    size_t refs;
    ps_store *store;
    uint64_t content_epoch, device_epoch;
    int ready;
    void *object;
    ps_object_ops ops;
};

struct ps_frame {
    size_t refs;
    ps_store *store;
    ps_scene *scene;
    ps_scene_desc desc;
    uint64_t device_epoch, serial, release_fence;
    int complete;
};

static int valid_target(const ps_target *t)
{
    return t && t->window_epoch && t->content_epoch && t->width && t->height
        && t->dpi && t->required_components;
}

static int matches_target(const ps_store *s, const ps_scene_desc *d)
{
    return d->window_epoch == s->target.window_epoch
        && d->content_epoch == s->target.content_epoch
        && d->width == s->target.width && d->height == s->target.height
        && d->dpi == s->target.dpi;
}

static void scene_retain(ps_scene *scene) { if (scene) ++scene->refs; }
static void scene_release(ps_scene *scene)
{
    if (!scene || --scene->refs) return;
    for (size_t i = 0; i < scene->resource_count; ++i)
        ps_resource_release(scene->resources[i]);
    free(scene->resources);
    free(scene);
}

static void invalidate_scenes(ps_store *s)
{
    ps_scene *queued = s->queued, *accepted = s->accepted;
    s->queued = s->accepted = NULL;
    /* Published revision describes the CURRENT target, never an old viewport.
     * The native presenter may separately retain an old safe fallback image. */
    s->presented_revision = 0;
    scene_release(queued);
    scene_release(accepted);
}

ps_store *ps_store_create(const ps_target *target)
{
    if (!valid_target(target)) return NULL;
    ps_store *s = calloc(1, sizeof(*s));
    if (!s) return NULL;
    s->refs = 1;
    s->target = *target;
    s->device_epoch = 1;
    return s;
}

void ps_store_retain(ps_store *s) { if (s) ++s->refs; }
void ps_store_release(ps_store *s)
{
    if (!s || --s->refs) return;
    /* close() has already detached owned scenes. Tokens hold their own refs. */
    free(s);
}

ps_result ps_store_set_target(ps_store *s, const ps_target *t)
{
    if (!s || !valid_target(t)) return PS_ERR_ARGUMENT;
    if (s->closed) return PS_CLOSED;
    if (t->window_epoch < s->target.window_epoch
        || t->content_epoch < s->target.content_epoch) return PS_NOT_MONOTONIC;
    int geometry_changed = t->width != s->target.width
        || t->height != s->target.height || t->dpi != s->target.dpi;
    if (geometry_changed && t->window_epoch == s->target.window_epoch)
        return PS_ERR_ARGUMENT;
    if (t->window_epoch == s->target.window_epoch
        && t->content_epoch == s->target.content_epoch) {
        return t->required_components == s->target.required_components
            ? PS_OK : PS_ERR_ARGUMENT;
    }
    s->target = *t;
    invalidate_scenes(s);
    return PS_OK;
}

ps_result ps_store_reset_device(ps_store *s)
{
    if (!s) return PS_ERR_ARGUMENT;
    if (s->closed) return PS_CLOSED;
    if (s->device_epoch == UINT64_MAX) return PS_ERR_ARGUMENT;
    ++s->device_epoch;
    invalidate_scenes(s);
    return PS_OK;
}

void ps_store_close(ps_store *s)
{
    if (!s || s->closed) return;
    s->closed = 1;
    invalidate_scenes(s);
}

ps_stats ps_store_stats(const ps_store *s)
{
    ps_stats result = {0};
    if (!s) return result;
    result.device_epoch = s->device_epoch;
    result.queued_revision = s->queued ? s->queued->desc.revision : 0;
    result.accepted_revision = s->accepted ? s->accepted->desc.revision : 0;
    result.presented_revision = s->presented_revision;
    result.last_issued_fence = s->last_issued_fence;
    result.live_resources = s->live_resources;
    result.gpu_frames = s->gpu_frames;
    result.closed = s->closed;
    return result;
}

ps_resource *ps_resource_create(ps_store *s, uint64_t content_epoch,
                                void *object, ps_object_ops ops)
{
    if (!s || s->closed || !object || !ops.retain || !ops.release) return NULL;
    ps_resource *r = calloc(1, sizeof(*r));
    if (!r) return NULL;
    r->refs = 1;
    r->store = s;
    r->content_epoch = content_epoch;
    r->device_epoch = s->device_epoch;
    r->object = object;
    r->ops = ops;
    ps_store_retain(s);
    ++s->live_resources;
    ops.retain(object);
    return r;
}

void ps_resource_retain(ps_resource *r) { if (r) ++r->refs; }
void ps_resource_release(ps_resource *r)
{
    if (!r || --r->refs) return;
    ps_store *s = r->store;
    r->ops.release(r->object);
    --s->live_resources;
    free(r);
    ps_store_release(s);
}

ps_result ps_resource_mark_ready(ps_resource *r)
{
    if (!r) return PS_ERR_ARGUMENT;
    if (r->store->closed) return PS_CLOSED;
    if (r->device_epoch != r->store->device_epoch) return PS_STALE;
    r->ready = 1;
    return PS_OK;
}

const void *ps_resource_payload(const ps_resource *r)
{
    return r ? r->object : NULL;
}

ps_result ps_store_submit(ps_store *s, const ps_scene_desc *d,
                          ps_resource *const *resources, size_t count)
{
    if (!s || !d || !d->revision || (count && !resources)
        || count > SIZE_MAX / sizeof(*resources)) return PS_ERR_ARGUMENT;
    if (s->closed) return PS_CLOSED;
    if (!matches_target(s, d)) return PS_STALE;
    if ((d->components & s->target.required_components) != s->target.required_components)
        return PS_INCOMPLETE;
    if (d->revision <= s->newest_revision) return PS_NOT_MONOTONIC;
    for (size_t i = 0; i < count; ++i) {
        ps_resource *r = resources[i];
        if (!r || r->store != s) return PS_ERR_ARGUMENT;
        if (r->device_epoch != s->device_epoch
            || (r->content_epoch && r->content_epoch != d->content_epoch)) return PS_STALE;
    }
    ps_scene *scene = calloc(1, sizeof(*scene));
    if (!scene) return PS_NO_MEMORY;
    if (count) {
        scene->resources = malloc(count * sizeof(*scene->resources));
        if (!scene->resources) { free(scene); return PS_NO_MEMORY; }
    }
    scene->refs = 1;
    scene->desc = *d;
    scene->device_epoch = s->device_epoch;
    scene->resource_count = count;
    for (size_t i = 0; i < count; ++i) {
        scene->resources[i] = resources[i];
        ps_resource_retain(resources[i]);
    }
    ps_scene *old = s->queued;
    s->queued = scene;
    s->newest_revision = d->revision;
    scene_release(old);
    return PS_QUEUED;
}

ps_result ps_store_accept_ready(ps_store *s)
{
    if (!s) return PS_ERR_ARGUMENT;
    if (s->closed) return PS_CLOSED;
    ps_scene *scene = s->queued;
    if (!scene) return PS_NOTHING;
    if (!matches_target(s, &scene->desc) || scene->device_epoch != s->device_epoch)
        return PS_STALE;
    for (size_t i = 0; i < scene->resource_count; ++i)
        if (!scene->resources[i]->ready) return PS_NOT_READY;
    ps_scene *old = s->accepted;
    s->accepted = scene;
    s->queued = NULL;
    scene_release(old);
    return PS_ACCEPTED;
}

ps_result ps_store_begin_frame(ps_store *s, uint64_t fence, ps_frame **out)
{
    if (out) *out = NULL;
    if (!s || !out || !fence) return PS_ERR_ARGUMENT;
    if (s->closed) return PS_CLOSED;
    if (!s->accepted) return PS_NOTHING;
    if (fence <= s->last_issued_fence) return PS_NOT_MONOTONIC;
    if (s->frame_serial == UINT64_MAX) return PS_ERR_ARGUMENT;
    ps_frame *frame = calloc(1, sizeof(*frame));
    if (!frame) return PS_NO_MEMORY;
    frame->refs = 2; /* caller + GPU-use hold */
    frame->store = s;
    frame->scene = s->accepted;
    frame->desc = s->accepted->desc;
    frame->device_epoch = s->device_epoch;
    frame->serial = ++s->frame_serial;
    frame->release_fence = fence;
    scene_retain(frame->scene);
    ps_store_retain(s);
    ++s->gpu_frames;
    s->last_issued_fence = fence;
    *out = frame;
    return PS_OK;
}

void ps_frame_retain(ps_frame *frame) { if (frame) ++frame->refs; }
void ps_frame_release(ps_frame *frame)
{
    if (!frame || --frame->refs) return;
    ps_store *s = frame->store;
    free(frame);
    ps_store_release(s);
}

const ps_scene_desc *ps_frame_desc(const ps_frame *frame)
{
    return frame ? &frame->desc : NULL;
}

size_t ps_frame_resource_count(const ps_frame *frame)
{
    return frame && frame->scene ? frame->scene->resource_count : 0;
}

ps_resource *ps_frame_resource_acquire(const ps_frame *frame, size_t index)
{
    if (!frame || !frame->scene || index >= frame->scene->resource_count) return NULL;
    ps_resource *r = frame->scene->resources[index];
    ps_resource_retain(r);
    return r;
}

ps_result ps_frame_check(const ps_frame *frame)
{
    if (!frame) return PS_ERR_ARGUMENT;
    ps_store *s = frame->store;
    if (s->closed) return PS_CLOSED;
    if (frame->complete || !matches_target(s, &frame->desc)
        || frame->device_epoch != s->device_epoch) return PS_STALE;
    return PS_OK;
}

ps_result ps_frame_present(ps_frame *frame)
{
    ps_result check = ps_frame_check(frame);
    if (check != PS_OK) return check;
    ps_store *s = frame->store;
    if (frame->serial <= s->presented_serial) return PS_STALE;
    s->presented_serial = frame->serial;
    s->presented_revision = frame->desc.revision;
    return PS_PRESENTED;
}

ps_result ps_frame_complete(ps_frame *frame, uint64_t completed_fence)
{
    if (!frame) return PS_ERR_ARGUMENT;
    if (frame->complete) return PS_OK;
    if (completed_fence < frame->release_fence) return PS_NOT_READY;
    frame->complete = 1;
    ps_scene *scene = frame->scene;
    frame->scene = NULL;
    --frame->store->gpu_frames;
    scene_release(scene);
    ps_frame_release(frame); /* release GPU-use hold, not caller ownership */
    return PS_OK;
}
