/* SPDX-License-Identifier: LGPL-2.1-or-later */
#ifndef VIEWER_WINDOW_STATE_H
#define VIEWER_WINDOW_STATE_H

#include <stdbool.h>
#include <stdint.h>

/* One native owner serializes ALL calls. No function calls Win32 or blocks.
 * Window ids identify lifetimes, not reusable HWND numeric values.
 * Only the owner may execute returned actions. The presenter must keep a
 * committed surface's explicit, aspect-preserving mapping while awaiting a
 * replacement; KEEP_COMMITTED is never permission to stretch an old buffer.
 */
enum vpw_mode { VPW_NORMAL, VPW_MAXIMIZED, VPW_FULLSCREEN };
enum vpw_phase { VPW_PREPARING, VPW_VISIBLE, VPW_SUSPENDED,
                 VPW_CLOSING, VPW_DESTROYED };
enum vpw_code { VPW_OK, VPW_STALE, VPW_INVALID, VPW_CLOSED, VPW_NOT_READY };
enum vpw_action {
    VPW_NONE             = 0,
    VPW_APPLY_TARGET     = 1u << 0,
    VPW_REQUEST_FRAME    = 1u << 1,
    VPW_KEEP_COMMITTED   = 1u << 2,
    VPW_INVALIDATE_FRAME = 1u << 3,
    VPW_SHOW             = 1u << 4,
    VPW_HIDE             = 1u << 5,
    VPW_DRAIN            = 1u << 6,
    VPW_DESTROY          = 1u << 7,
};
struct vpw_result { enum vpw_code code; unsigned actions; };
struct vpw_viewport {
    uint32_t width, height, dpi;
    uint64_t output_revision;
};
struct vpw_request {
    uint64_t id;
    enum vpw_mode mode;
    bool minimized;
    /* Exact resolved client viewport, if known. False allows the OS to choose
     * it (e.g. fullscreen). The owner resolves constraints before requesting;
     * a clamped actual size is not silently treated as this exact target. */
    bool exact_viewport;
    struct vpw_viewport viewport;
};
struct vpw_observation {
    uint64_t window_id, serial;
    enum vpw_mode mode;
    bool minimized;
    struct vpw_viewport viewport;
};
struct vpw_frame_token {
    uint64_t window_id, epoch, request_id, frame_id;
    struct vpw_viewport viewport;
};
struct vpw_state {
    uint64_t window_id, epoch, observation_serial, frame_serial;
    enum vpw_phase phase;
    struct vpw_request desired;
    enum vpw_mode actual_mode;
    bool actual_minimized, drawable, shown, destroy_requested;
    /* Last valid drawable dimensions survive minimization/zero-size events. */
    struct vpw_viewport actual;
    bool frame_pending, displayed_valid;
    struct vpw_frame_token pending, displayed;
};

/* Called AFTER the owner creates a hidden native window. */
struct vpw_result vpw_init(struct vpw_state *, uint64_t window_id);
struct vpw_result vpw_request(struct vpw_state *, const struct vpw_request *);
/* Native user actions (drag resize, system maximize, monitor/DPI changes) must
 * first be adopted as a new desired request by the owner. An exact request is
 * deliberately not weakened just because a different size was observed.
 * Observations are sequenced at the owner's event ingress. Even an observation
 * caused by an older request describes physical reality; it may be accepted,
 * but cannot unlock a frame for a different desired target. */
struct vpw_result vpw_observe(struct vpw_state *, const struct vpw_observation *);
struct vpw_result vpw_begin_frame(struct vpw_state *, struct vpw_frame_token *);
/* This is a successful presenter surface-commit acknowledgement, NOT a Lua or
 * command callback, and not a promise that DWM has physically scanned it out. */
struct vpw_result vpw_presented(struct vpw_state *, const struct vpw_frame_token *);
/* Replace an unexpectedly lost/recreated native window with an ALREADY HIDDEN
 * one. A lifetime id must increase; using a recycled HWND as id is forbidden. */
struct vpw_result vpw_recreate(struct vpw_state *, uint64_t window_id);
struct vpw_result vpw_close(struct vpw_state *);
/* Called only after presenter/worker references and GPU work are drained. */
struct vpw_result vpw_drained(struct vpw_state *);
struct vpw_result vpw_destroyed(struct vpw_state *, uint64_t window_id);

#endif
