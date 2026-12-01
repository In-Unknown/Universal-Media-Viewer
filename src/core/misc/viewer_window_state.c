/* SPDX-License-Identifier: LGPL-2.1-or-later */
#include "viewer_window_state.h"

#include <limits.h>

static struct vpw_result result(enum vpw_code code, unsigned actions)
{
    return (struct vpw_result){code, actions};
}

static bool valid_mode(enum vpw_mode mode)
{
    return mode >= VPW_NORMAL && mode <= VPW_FULLSCREEN;
}

static bool valid_view(struct vpw_viewport v)
{
    return v.width && v.height && v.dpi &&
           v.width <= INT_MAX && v.height <= INT_MAX;
}

static bool same_view(struct vpw_viewport a, struct vpw_viewport b)
{
    return a.width == b.width && a.height == b.height && a.dpi == b.dpi &&
           a.output_revision == b.output_revision;
}

static bool closed(const struct vpw_state *s)
{
    return s->phase == VPW_CLOSING || s->phase == VPW_DESTROYED;
}

static bool target_ready(const struct vpw_state *s)
{
    return !closed(s) && s->drawable && !s->actual_minimized &&
           !s->desired.minimized && s->actual_mode == s->desired.mode &&
           (!s->desired.exact_viewport ||
            same_view(s->desired.viewport, s->actual));
}

static unsigned retained(const struct vpw_state *s)
{
    return s->displayed_valid ? VPW_KEEP_COMMITTED : VPW_NONE;
}

/* Epoch exhaustion is fail-closed rather than wrapping and accepting old work. */
static bool advance(struct vpw_state *s)
{
    s->frame_pending = false;
    if (s->epoch == UINT64_MAX) {
        s->phase = VPW_CLOSING;
        return false;
    }
    ++s->epoch;
    return true;
}

static struct vpw_result exhausted(void)
{
    return result(VPW_CLOSED, VPW_HIDE | VPW_INVALIDATE_FRAME | VPW_DRAIN);
}

struct vpw_result vpw_init(struct vpw_state *s, uint64_t id)
{
    if (!s || !id)
        return result(VPW_INVALID, VPW_NONE);
    *s = (struct vpw_state){.window_id = id, .epoch = 1,
                           .phase = VPW_PREPARING};
    return result(VPW_OK, VPW_NONE);
}

struct vpw_result vpw_request(struct vpw_state *s, const struct vpw_request *r)
{
    if (!s || !r || !r->id || !valid_mode(r->mode) ||
        (r->exact_viewport && !valid_view(r->viewport)))
        return result(VPW_INVALID, VPW_NONE);
    if (closed(s))
        return result(VPW_CLOSED, VPW_NONE);
    if (r->id <= s->desired.id)
        return result(VPW_STALE, VPW_NONE);
    if (!advance(s))
        return exhausted();
    s->desired = *r;
    unsigned actions = VPW_APPLY_TARGET | VPW_INVALIDATE_FRAME | retained(s);
    if (r->minimized) {
        s->phase = VPW_SUSPENDED;
    } else if (target_ready(s)) {
        actions |= VPW_REQUEST_FRAME;
    }
    return result(VPW_OK, actions);
}

struct vpw_result vpw_observe(struct vpw_state *s, const struct vpw_observation *o)
{
    if (!s || !o || !o->serial || !valid_mode(o->mode))
        return result(VPW_INVALID, VPW_NONE);
    if (closed(s))
        return result(VPW_CLOSED, VPW_NONE);
    if (o->window_id != s->window_id || o->serial <= s->observation_serial)
        return result(VPW_STALE, VPW_NONE);
    const bool drawable = !o->minimized && valid_view(o->viewport);
    const bool changed = s->actual_minimized != o->minimized ||
                         s->actual_mode != o->mode || s->drawable != drawable ||
                         (drawable && !same_view(s->actual, o->viewport));
    s->observation_serial = o->serial;
    if (!changed)
        return result(VPW_OK, VPW_NONE);
    if (!advance(s))
        return exhausted();
    s->actual_mode = o->mode;
    s->actual_minimized = o->minimized;
    s->drawable = drawable;
    if (drawable)
        s->actual = o->viewport;
    if (!drawable || s->desired.minimized)
        s->phase = VPW_SUSPENDED;
    else
        s->phase = s->shown ? VPW_VISIBLE : VPW_PREPARING;
    unsigned actions = VPW_INVALIDATE_FRAME | retained(s);
    if (target_ready(s))
        actions |= VPW_REQUEST_FRAME;
    return result(VPW_OK, actions);
}

struct vpw_result vpw_begin_frame(struct vpw_state *s, struct vpw_frame_token *out)
{
    if (!s || !out)
        return result(VPW_INVALID, VPW_NONE);
    if (closed(s))
        return result(VPW_CLOSED, VPW_NONE);
    if (!target_ready(s))
        return result(VPW_NOT_READY, VPW_NONE);
    if (s->frame_serial == UINT64_MAX) {
        s->phase = VPW_CLOSING;
        s->frame_pending = false;
        return exhausted();
    }
    *out = (struct vpw_frame_token){
        .window_id = s->window_id, .epoch = s->epoch,
        .request_id = s->desired.id, .frame_id = ++s->frame_serial,
        .viewport = s->actual,
    };
    s->pending = *out;
    s->frame_pending = true;
    return result(VPW_OK, VPW_NONE);
}

struct vpw_result vpw_presented(struct vpw_state *s, const struct vpw_frame_token *f)
{
    if (!s || !f)
        return result(VPW_INVALID, VPW_NONE);
    if (closed(s))
        return result(VPW_CLOSED, VPW_NONE);
    if (!s->frame_pending || !target_ready(s) || f->window_id != s->window_id ||
        f->epoch != s->epoch || f->request_id != s->desired.id ||
        f->frame_id != s->pending.frame_id || !same_view(f->viewport, s->actual))
        return result(VPW_STALE, VPW_NONE);
    s->displayed = *f;
    s->displayed_valid = true;
    s->frame_pending = false;
    s->phase = VPW_VISIBLE;
    unsigned actions = s->shown ? VPW_NONE : VPW_SHOW;
    s->shown = true;
    return result(VPW_OK, actions);
}

struct vpw_result vpw_recreate(struct vpw_state *s, uint64_t id)
{
    if (!s || !id)
        return result(VPW_INVALID, VPW_NONE);
    if (closed(s))
        return result(VPW_CLOSED, VPW_NONE);
    if (id <= s->window_id)
        return result(VPW_STALE, VPW_NONE);
    if (!advance(s))
        return exhausted();
    s->window_id = id;
    s->observation_serial = 0;
    s->drawable = s->shown = s->displayed_valid = false;
    s->actual_minimized = false;
    s->phase = VPW_PREPARING;
    return result(VPW_OK, VPW_INVALIDATE_FRAME | VPW_APPLY_TARGET);
}

struct vpw_result vpw_close(struct vpw_state *s)
{
    if (!s)
        return result(VPW_INVALID, VPW_NONE);
    if (closed(s))
        return result(VPW_CLOSED, VPW_NONE);
    (void)advance(s);
    s->phase = VPW_CLOSING;
    s->frame_pending = false;
    return result(VPW_OK, VPW_HIDE | VPW_INVALIDATE_FRAME | VPW_DRAIN);
}

struct vpw_result vpw_drained(struct vpw_state *s)
{
    if (!s)
        return result(VPW_INVALID, VPW_NONE);
    if (s->phase != VPW_CLOSING)
        return result(s->phase == VPW_DESTROYED ? VPW_CLOSED : VPW_NOT_READY,
                      VPW_NONE);
    if (s->destroy_requested)
        return result(VPW_STALE, VPW_NONE);
    s->destroy_requested = true;
    return result(VPW_OK, VPW_DESTROY);
}

struct vpw_result vpw_destroyed(struct vpw_state *s, uint64_t id)
{
    if (!s)
        return result(VPW_INVALID, VPW_NONE);
    if (id != s->window_id)
        return result(VPW_STALE, VPW_NONE);
    if (s->phase == VPW_DESTROYED)
        return result(VPW_CLOSED, VPW_NONE);
    /* Unexpected native destruction also closes the state, without waiting for
     * its owner to observe a regular CLOSE/DESTROY sequence. */
    (void)advance(s);
    s->phase = VPW_DESTROYED;
    s->shown = s->drawable = s->displayed_valid = false;
    return result(VPW_OK, VPW_INVALIDATE_FRAME | VPW_DRAIN);
}
