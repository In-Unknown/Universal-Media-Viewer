#ifndef MPV_VIEWER_SCENE_H
#define MPV_VIEWER_SCENE_H

#include <stdbool.h>
#include <stdint.h>

struct mpv_global;
struct osd_state;
struct mpv_node;
struct viewer_scene_frame;

/* osd_create/free lifecycle. VO callbacks must stop before destroy; outstanding
 * frame tokens may still retire safely, but new global lookups may not occur. */
void viewer_scene_init(struct mpv_global *global, struct osd_state *osd);
void viewer_scene_destroy(struct mpv_global *global);
bool viewer_scene_enabled(struct mpv_global *global);
bool viewer_scene_enable(struct mpv_global *global, bool enabled);
void viewer_scene_status(struct mpv_global *global, struct mpv_node *result);
bool viewer_scene_submit_json(struct mpv_global *global, const char *json,
                              struct mpv_node *result);

/* Native Window/VO owner only. Both epochs are monotonic and nonzero; resizing
 * or DPI changes require a new window epoch. Call before begin, not from JSON. */
bool viewer_scene_set_target(struct mpv_global *global,
                             uint64_t window_epoch, uint64_t content_epoch,
                             int width, int height, int dpi);
uint64_t viewer_scene_new_content(struct mpv_global *global);
uint64_t viewer_scene_content_epoch(struct mpv_global *global);
bool viewer_scene_update_viewport(struct mpv_global *global,
                                  int width, int height, int dpi);
void viewer_scene_device_reset(struct mpv_global *global);
void viewer_scene_close(struct mpv_global *global);

/* VO thread, before any osd_render/osd_draw for this frame (never while holding
 * the OSD lock). Acquires one immutable snapshot and atomically applies all of
 * its ASS and bitmap components. NULL in enabled mode means no matching scene;
 * the caller must use its explicit safe fallback, not render old OSD stretched.
 * The target is authoritative; this method cannot resize it or infer identity. */
struct viewer_scene_frame *viewer_scene_begin(struct mpv_global *global,
                                              struct osd_state *osd,
                                              uint64_t render_epoch);
uint64_t viewer_scene_render_epoch(struct mpv_global *);
/* Only after successful actual frame submission. This is not command ack. */
bool viewer_scene_present(struct viewer_scene_frame *frame);
bool viewer_scene_frame_current(struct viewer_scene_frame *frame);
/* Only after this frame's GPU reads are complete (or device teardown proves
 * that no reads remain). Takes/destroys the caller's frame token. */
void viewer_scene_retire(struct viewer_scene_frame *frame);

/* Successful lock must pair with unlock; does not lock Win32/DWM. */
bool viewer_scene_lock_present(struct viewer_scene_frame *frame);
bool viewer_scene_unlock_present(struct viewer_scene_frame *frame, bool submitted);
void viewer_scene_set_presenter(struct mpv_global *, bool supported);
void viewer_scene_window_observed(struct mpv_global *, uint64_t owner_id, uint64_t owner_epoch,
                                 int width, int height, int dpi,
                                 bool drawable, bool shown);
bool viewer_scene_upload(struct mpv_global *, const char *json, struct mpv_node *);
bool viewer_scene_part(struct mpv_global *, const char *json, struct mpv_node *);
void viewer_scene_release_bitmap(struct mpv_global *, int64_t handle);
#endif
