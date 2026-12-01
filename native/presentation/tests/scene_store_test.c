#include "viewer_scene_store.h"

#include <assert.h>
#include <stdio.h>
#include <string.h>

typedef struct object { int refs, releases, destroyed, value; } object;
static void object_retain(void *p)
{
    object *o = p;
    assert(o->refs > 0 && !o->destroyed);
    ++o->refs;
}
static void object_release(void *p)
{
    object *o = p;
    assert(o->refs > 0 && !o->destroyed);
    ++o->releases;
    if (!--o->refs) o->destroyed = 1;
}
static const ps_object_ops object_ops = {object_retain, object_release};

static ps_target target(uint64_t window, uint64_t content, uint32_t width)
{
    ps_target t = {window, content, width, 600, 96, 7};
    return t;
}
static ps_scene_desc description(ps_target t, uint64_t revision)
{
    ps_scene_desc d = {t.window_epoch, t.content_epoch, revision,
                       t.width, t.height, t.dpi, t.required_components};
    return d;
}
static ps_resource *resource(ps_store *s, uint64_t content, object *o, int ready)
{
    *o = (object){1, 0, 0, 42};
    ps_resource *r = ps_resource_create(s, content, o, object_ops);
    assert(r && o->refs == 2);
    object_release(o); /* caller transfers its object ownership via retain */
    assert(o->refs == 1);
    if (ready) assert(ps_resource_mark_ready(r) == PS_OK);
    return r;
}
static void finish(ps_frame *frame, uint64_t fence)
{
    assert(ps_frame_complete(frame, fence) == PS_OK);
    ps_frame_release(frame);
}

static void pending_and_stages(void)
{
    ps_target t = target(1, 1, 800);
    ps_store *s = ps_store_create(&t);
    object o;
    ps_resource *r = resource(s, 1, &o, 0);
    ps_scene_desc d = description(t, 1);
    ps_frame *frame = NULL;
    assert(ps_store_submit(s, &d, &r, 1) == PS_QUEUED);
    assert(ps_store_stats(s).queued_revision == 1);
    assert(ps_store_stats(s).accepted_revision == 0);
    assert(ps_store_stats(s).presented_revision == 0);
    assert(ps_store_accept_ready(s) == PS_NOT_READY);
    assert(ps_store_begin_frame(s, 1, &frame) == PS_NOTHING && !frame);
    assert(ps_resource_mark_ready(r) == PS_OK);
    assert(ps_store_accept_ready(s) == PS_ACCEPTED);
    assert(ps_store_stats(s).queued_revision == 0);
    assert(ps_store_stats(s).accepted_revision == 1);
    assert(ps_store_stats(s).presented_revision == 0);
    d.width = 1; /* producer memory is not the immutable scene storage */
    assert(ps_store_begin_frame(s, 1, &frame) == PS_OK);
    assert(ps_frame_desc(frame)->width == 800);
    assert(ps_frame_resource_count(frame) == 1);
    ps_resource *owned = ps_frame_resource_acquire(frame, 0);
    assert(owned && ((const object *)ps_resource_payload(owned))->value == 42);
    ps_resource_release(owned);
    assert(!ps_frame_resource_acquire(frame, 1));
    assert(ps_frame_present(frame) == PS_PRESENTED);
    assert(ps_store_stats(s).presented_revision == 1);
    assert(ps_frame_present(frame) == PS_STALE);
    assert(ps_frame_complete(frame, 0) == PS_NOT_READY);
    assert(ps_store_stats(s).gpu_frames == 1);
    finish(frame, 1);
    assert(ps_store_stats(s).gpu_frames == 0);
    ps_resource_release(r);
    assert(!o.destroyed); /* accepted scene still owns the resource */
    ps_store_close(s);
    assert(o.destroyed && ps_store_stats(s).live_resources == 0);
    ps_store_release(s);
}

static void incomplete_and_latest_candidate(void)
{
    ps_target t = target(1, 1, 800);
    ps_store *s = ps_store_create(&t);
    object old_object, pending_object;
    ps_resource *old = resource(s, 1, &old_object, 1);
    ps_resource *pending = resource(s, 1, &pending_object, 0);
    ps_scene_desc d = description(t, 1);
    d.components = 3;
    assert(ps_store_submit(s, &d, &old, 1) == PS_INCOMPLETE);
    assert(!ps_store_stats(s).queued_revision);
    d.components = 7;
    assert(ps_store_submit(s, &d, &old, 1) == PS_QUEUED);
    assert(ps_store_accept_ready(s) == PS_ACCEPTED);
    d.revision = 2;
    assert(ps_store_submit(s, &d, &pending, 1) == PS_QUEUED);
    assert(ps_store_accept_ready(s) == PS_NOT_READY);
    assert(ps_store_stats(s).accepted_revision == 1);
    d.revision = 1;
    assert(ps_store_submit(s, &d, &old, 1) == PS_NOT_MONOTONIC);
    assert(ps_store_stats(s).queued_revision == 2);
    d.revision = 3;
    assert(ps_store_submit(s, &d, &old, 1) == PS_QUEUED);
    assert(ps_store_accept_ready(s) == PS_ACCEPTED);
    assert(ps_resource_mark_ready(pending) == PS_OK);
    assert(ps_store_accept_ready(s) == PS_NOTHING); /* late completion cannot revive rev2 */
    assert(ps_store_stats(s).accepted_revision == 3);
    ps_resource_release(old);
    ps_resource_release(pending);
    assert(pending_object.destroyed && !old_object.destroyed);
    ps_store_close(s);
    assert(old_object.destroyed);
    ps_store_release(s);
}

static void resize_aba_and_content_identity(void)
{
    ps_target a = target(1, 10, 800);
    ps_store *s = ps_store_create(&a);
    object o;
    ps_resource *r = resource(s, 10, &o, 1);
    ps_scene_desc old = description(a, 1);
    assert(ps_store_submit(s, &old, &r, 1) == PS_QUEUED);
    assert(ps_store_accept_ready(s) == PS_ACCEPTED);
    ps_frame *frame;
    assert(ps_store_begin_frame(s, 1, &frame) == PS_OK);
    ps_target invalid = a; invalid.width = 1200;
    assert(ps_store_set_target(s, &invalid) == PS_ERR_ARGUMENT);
    ps_target b = target(2, 10, 1200);
    assert(ps_store_set_target(s, &b) == PS_OK);
    assert(!ps_store_stats(s).accepted_revision);
    assert(ps_frame_present(frame) == PS_STALE);
    assert(ps_store_submit(s, &old, &r, 1) == PS_STALE);
    ps_target back_to_a = target(3, 10, 800);
    assert(ps_store_set_target(s, &back_to_a) == PS_OK);
    assert(ps_store_submit(s, &old, &r, 1) == PS_STALE); /* dimensions match, epoch does not */
    assert(ps_store_set_target(s, &a) == PS_NOT_MONOTONIC);
    ps_scene_desc fresh = description(back_to_a, 2);
    assert(ps_store_submit(s, &fresh, &r, 1) == PS_QUEUED);
    assert(ps_store_accept_ready(s) == PS_ACCEPTED);
    ps_target new_content = target(3, 11, 800);
    assert(ps_store_set_target(s, &new_content) == PS_OK);
    fresh = description(new_content, 3);
    assert(ps_store_submit(s, &fresh, &r, 1) == PS_STALE); /* same source dimensions do not imply identity */
    ps_resource_release(r);
    assert(!o.destroyed); /* old GPU frame still holds it after resize/content switch */
    finish(frame, 1);
    assert(o.destroyed);
    ps_store_close(s);
    ps_store_release(s);
}

static void presentation_order_and_fences(void)
{
    ps_target t = target(1, 1, 800);
    ps_store *s = ps_store_create(&t);
    object o;
    ps_resource *r = resource(s, 0, &o, 1);
    ps_scene_desc d = description(t, 1);
    assert(ps_store_submit(s, &d, &r, 1) == PS_QUEUED);
    assert(ps_store_accept_ready(s) == PS_ACCEPTED);
    ps_frame *first, *second, *invalid = NULL;
    assert(ps_store_begin_frame(s, 100, &first) == PS_OK);
    assert(ps_store_begin_frame(s, 100, &invalid) == PS_NOT_MONOTONIC && !invalid);
    d.revision = 2;
    assert(ps_store_submit(s, &d, &r, 1) == PS_QUEUED);
    assert(ps_store_accept_ready(s) == PS_ACCEPTED);
    assert(ps_store_begin_frame(s, 101, &second) == PS_OK);
    assert(ps_frame_present(second) == PS_PRESENTED);
    assert(ps_frame_present(first) == PS_STALE);
    assert(ps_store_stats(s).presented_revision == 2);
    ps_resource_release(r);
    ps_store_close(s);
    assert(!o.destroyed);
    assert(ps_frame_complete(second, 100) == PS_NOT_READY);
    finish(first, 100);
    assert(!o.destroyed && ps_store_stats(s).gpu_frames == 1);
    assert(ps_frame_complete(second, 101) == PS_OK);
    assert(ps_frame_complete(second, 101) == PS_OK); /* idempotent */
    assert(ps_frame_resource_count(second) == 0);
    assert(o.destroyed && ps_store_stats(s).gpu_frames == 0);
    ps_frame_release(second);
    ps_store_release(s);
}

static void device_reset_and_late_shutdown_completion(void)
{
    ps_target t = target(1, 1, 800);
    ps_store *s = ps_store_create(&t);
    object old_object, late_object;
    ps_resource *old = resource(s, 1, &old_object, 1);
    ps_resource *late = resource(s, 1, &late_object, 0);
    ps_scene_desc d = description(t, 1);
    assert(ps_store_submit(s, &d, &old, 1) == PS_QUEUED);
    assert(ps_store_accept_ready(s) == PS_ACCEPTED);
    ps_frame *frame;
    assert(ps_store_begin_frame(s, 9, &frame) == PS_OK);
    assert(ps_store_reset_device(s) == PS_OK);
    assert(ps_store_stats(s).device_epoch == 2);
    assert(ps_resource_mark_ready(late) == PS_STALE);
    assert(ps_frame_present(frame) == PS_STALE);
    d.revision = 2;
    assert(ps_store_submit(s, &d, &old, 1) == PS_STALE);
    ps_resource_release(old);
    assert(!old_object.destroyed);
    ps_store_close(s);
    ps_store_close(s);
    assert(ps_store_submit(s, &d, &late, 1) == PS_CLOSED);
    assert(ps_resource_mark_ready(late) == PS_CLOSED);
    assert(ps_frame_present(frame) == PS_CLOSED);
    ps_store_release(s); /* no public store reference remains */
    assert(ps_resource_mark_ready(late) == PS_CLOSED); /* token safely retains closed owner */
    ps_resource_release(late);
    assert(late_object.destroyed && !old_object.destroyed);
    assert(ps_frame_complete(frame, 8) == PS_NOT_READY);
    finish(frame, 9); /* final tokens reclaim store after GPU use ends */
    assert(old_object.destroyed);
}

static void references_and_foreign_resources(void)
{
    ps_target t = target(1, 1, 800);
    ps_store *s = ps_store_create(&t), *other = ps_store_create(&t);
    object o;
    ps_resource *r = resource(other, 0, &o, 1);
    ps_scene_desc d = description(t, 1);
    assert(ps_store_submit(s, &d, &r, 1) == PS_ERR_ARGUMENT);
    assert(!ps_resource_create(s, 0, &o, (ps_object_ops){NULL, object_release}));
    assert(!ps_resource_create(s, 0, NULL, object_ops));
    assert(ps_store_submit(s, &d, NULL, 1) == PS_ERR_ARGUMENT);
    ps_resource_release(r);
    assert(o.destroyed);
    ps_store_close(other); ps_store_release(other);

    ps_resource *owned = resource(s, 0, &o, 1);
    assert(ps_store_submit(s, &d, &owned, 1) == PS_QUEUED);
    assert(ps_store_accept_ready(s) == PS_ACCEPTED);
    ps_frame *f;
    assert(ps_store_begin_frame(s, 1, &f) == PS_OK);
    ps_frame_retain(f); /* asynchronous completion message owns this reference */
    ps_frame_release(f); /* render caller releases before completion */
    ps_resource_release(owned);
    ps_store_close(s);
    assert(!o.destroyed);
    assert(ps_frame_complete(f, 0) == PS_NOT_READY);
    assert(!o.destroyed);
    finish(f, 1);
    assert(o.destroyed);
    ps_store_release(s);
}

int main(void)
{
    pending_and_stages();
    incomplete_and_latest_candidate();
    resize_aba_and_content_identity();
    presentation_order_and_fences();
    device_reset_and_late_shutdown_completion();
    references_and_foreign_resources();
    puts("PASS 6 deterministic scene protocol groups (no window or GPU integration)");
    return 0;
}
