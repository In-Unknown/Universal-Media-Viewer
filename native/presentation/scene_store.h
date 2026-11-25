#ifndef VIEWER_SCENE_STORE_H
#define VIEWER_SCENE_STORE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* All calls, including completion callbacks, must be serialized by the owner.
 * Worker/GPU threads enqueue completion messages; they do not call this API
 * concurrently. Callback adapters must not reenter this API. */
typedef struct ps_store ps_store;
typedef struct ps_resource ps_resource;
typedef struct ps_frame ps_frame;

typedef enum ps_result {
    PS_OK = 0, PS_QUEUED = 1, PS_ACCEPTED = 2, PS_PRESENTED = 3,
    PS_ERR_ARGUMENT = -1, PS_CLOSED = -2, PS_STALE = -3,
    PS_INCOMPLETE = -4, PS_NOT_READY = -5, PS_NOTHING = -6,
    PS_NO_MEMORY = -7, PS_NOT_MONOTONIC = -8
} ps_result;

/* Authoritative native target. Epochs and dimensions are never supplied by an
 * untrusted scene producer as a replacement for this state. */
typedef struct ps_target {
    uint64_t window_epoch, content_epoch;
    uint32_t width, height, dpi;
    uint64_t required_components;
} ps_target;

typedef struct ps_scene_desc {
    uint64_t window_epoch, content_epoch, revision;
    uint32_t width, height, dpi;
    uint64_t components;
} ps_scene_desc;

/* Retain/release adapters may wrap mpv refcounted objects or a talloc reference.
 * The underlying payload must be immutable while any resource handle exists. */
typedef struct ps_object_ops {
    void (*retain)(void *object);
    void (*release)(void *object);
} ps_object_ops;

typedef struct ps_stats {
    uint64_t device_epoch;
    uint64_t queued_revision, accepted_revision, presented_revision;
    uint64_t last_issued_fence;
    size_t live_resources, gpu_frames;
    int closed;
} ps_stats;

ps_store *ps_store_create(const ps_target *target);
void ps_store_retain(ps_store *store);
/* Close before dropping the owning reference. Resource/frame tokens retain the
 * store so that late completion can safely run after the owner releases it. */
void ps_store_release(ps_store *store);
ps_result ps_store_set_target(ps_store *store, const ps_target *target);
ps_result ps_store_reset_device(ps_store *store);
void ps_store_close(ps_store *store);
ps_stats ps_store_stats(const ps_store *store);

/* content_epoch == 0 denotes a resource reusable across media identities.
 * Creation immediately retains object; there is no unretained-pointer API.
 * Resource readiness is independent of scene submission and GPU retirement. */
ps_resource *ps_resource_create(ps_store *store, uint64_t content_epoch,
                                void *object, ps_object_ops ops);
void ps_resource_retain(ps_resource *resource);
void ps_resource_release(ps_resource *resource);
ps_result ps_resource_mark_ready(ps_resource *resource);
const void *ps_resource_payload(const ps_resource *resource);

/* The descriptor and handle array are copied. Successful submission takes its
 * own references; callers keep ownership of their handles in every outcome.
 * A newer valid candidate replaces the queued candidate, not the accepted one. */
ps_result ps_store_submit(ps_store *store, const ps_scene_desc *desc,
                          ps_resource *const *resources, size_t resource_count);
ps_result ps_store_accept_ready(ps_store *store);

/* One monotonically increasing fence domain (one GPU queue) per store.
 * Returned frame has one caller reference AND an internal GPU-use reference.
 * Dropping caller ownership cannot reclaim resources before fence completion. */
ps_result ps_store_begin_frame(ps_store *store, uint64_t release_fence,
                               ps_frame **out_frame);
void ps_frame_retain(ps_frame *frame);
void ps_frame_release(ps_frame *frame);
const ps_scene_desc *ps_frame_desc(const ps_frame *frame);
size_t ps_frame_resource_count(const ps_frame *frame);
/* Returns an owning resource reference, never a borrowed raw object pointer. */
ps_resource *ps_frame_resource_acquire(const ps_frame *frame, size_t index);

/* Call at the native presentation boundary, not at command acceptance. This
 * records a checked logical presentation; it cannot itself synchronize DWM. */
ps_result ps_frame_present(ps_frame *frame);
/* Read-only validation. The adapter still owns exclusion with native target
 * application; this call alone is not an atomic check-and-Present primitive. */
ps_result ps_frame_check(const ps_frame *frame);
/* completed_fence is a value confirmed by the GPU fence, not a command callback.
 * After device loss the adapter must first prove no GPU use remains. Completion
 * is idempotent and remains legal after close/reset/target invalidation. */
ps_result ps_frame_complete(ps_frame *frame, uint64_t completed_fence);

#ifdef __cplusplus
}
#endif
#endif
