/* SPDX-License-Identifier: LGPL-2.1-or-later */
#include "viewer_window_state.h"
#include <assert.h>
#include <limits.h>
#include <stdio.h>

static struct vpw_viewport view(uint32_t w, uint32_t h, uint32_t dpi, uint64_t out)
{
    return (struct vpw_viewport){w, h, dpi, out};
}

static struct vpw_result observe(struct vpw_state *s, enum vpw_mode mode,
                                bool minimized, struct vpw_viewport v)
{
    struct vpw_observation o = {s->window_id, s->observation_serial + 1,
                               mode, minimized, v};
    return vpw_observe(s, &o);
}

static void request(struct vpw_state *s, enum vpw_mode mode, bool minimized,
                    const struct vpw_viewport *v)
{
    struct vpw_request r = {.id = s->desired.id + 1, .mode = mode,
                            .minimized = minimized, .exact_viewport = v != NULL};
    if (v)
        r.viewport = *v;
    struct vpw_result x = vpw_request(s, &r);
    assert(x.code == VPW_OK && (x.actions & VPW_APPLY_TARGET));
    assert(!(x.actions & VPW_SHOW));
}

static struct vpw_frame_token frame(struct vpw_state *s)
{
    struct vpw_frame_token f;
    assert(vpw_begin_frame(s, &f).code == VPW_OK);
    return f;
}

static void startup(void)
{
    struct vpw_state s;
    struct vpw_frame_token f;
    assert(vpw_init(&s, 1).actions == VPW_NONE);
    assert(vpw_begin_frame(&s, &f).code == VPW_NOT_READY);
    assert(!(observe(&s, VPW_NORMAL, false, view(0, 0, 96, 1)).actions & VPW_SHOW));
    struct vpw_viewport expected = view(1100, 800, 192, 1);
    request(&s, VPW_NORMAL, false, &expected);
    observe(&s, VPW_NORMAL, false, view(640, 480, 192, 1));
    assert(vpw_begin_frame(&s, &f).code == VPW_NOT_READY);
    assert(!s.shown);
    observe(&s, VPW_NORMAL, false, expected);
    f = frame(&s);
    struct vpw_frame_token wrong = f;
    wrong.viewport.width--;
    assert(vpw_presented(&s, &wrong).code == VPW_STALE && !s.shown);
    assert(vpw_presented(&s, &f).actions == VPW_SHOW);
    assert(s.shown && s.phase == VPW_VISIBLE && s.displayed_valid);
    assert(vpw_presented(&s, &f).code == VPW_STALE);
}

static void aba_and_requests(void)
{
    struct vpw_state s;
    vpw_init(&s, 1);
    struct vpw_viewport a = view(1100, 800, 96, 1), b = view(1920, 1080, 96, 1);
    observe(&s, VPW_NORMAL, false, a);
    struct vpw_frame_token original = frame(&s);
    request(&s, VPW_FULLSCREEN, false, NULL);
    observe(&s, VPW_FULLSCREEN, false, b);
    struct vpw_frame_token fullscreen = frame(&s);
    request(&s, VPW_NORMAL, false, &a);
    observe(&s, VPW_NORMAL, false, a);
    assert(vpw_presented(&s, &original).code == VPW_STALE);
    assert(vpw_presented(&s, &fullscreen).code == VPW_STALE);
    struct vpw_frame_token fresh = frame(&s);
    assert(vpw_presented(&s, &fresh).actions & VPW_SHOW);
    struct vpw_request stale = {.id = 1, .mode = VPW_MAXIMIZED};
    assert(vpw_request(&s, &stale).code == VPW_STALE);
    assert(s.desired.mode == VPW_NORMAL);
    request(&s, VPW_MAXIMIZED, false, NULL);
    /* A late physical fullscreen observation is recorded, but cannot publish
     * a fullscreen frame after MAXIMIZED became the desired target. */
    observe(&s, VPW_FULLSCREEN, false, b);
    assert(vpw_begin_frame(&s, &fresh).code == VPW_NOT_READY);
    observe(&s, VPW_MAXIMIZED, false, b);
    fresh = frame(&s);
    assert(vpw_presented(&s, &fresh).code == VPW_OK);
}

static void minimize_and_dpi(void)
{
    struct vpw_state s;
    vpw_init(&s, 8);
    struct vpw_viewport a = view(1100, 800, 192, 1);
    observe(&s, VPW_NORMAL, false, a);
    struct vpw_frame_token f = frame(&s);
    vpw_presented(&s, &f);
    uint64_t old_epoch = s.epoch;
    request(&s, VPW_NORMAL, true, NULL);
    observe(&s, VPW_NORMAL, true, view(314, 50, 192, 1));
    assert(s.actual.width == 1100 && s.actual.height == 800);
    assert(s.displayed.viewport.width == 1100 && s.phase == VPW_SUSPENDED);
    assert(vpw_begin_frame(&s, &f).code == VPW_NOT_READY);
    assert(vpw_presented(&s, &s.displayed).code == VPW_STALE);
    request(&s, VPW_NORMAL, false, NULL);
    observe(&s, VPW_NORMAL, false, a);
    assert(s.epoch > old_epoch);
    f = frame(&s);
    assert(vpw_presented(&s, &f).code == VPW_OK);
    f = frame(&s);
    a.dpi = 144;
    observe(&s, VPW_NORMAL, false, a);
    assert(vpw_presented(&s, &f).code == VPW_STALE);
    f = frame(&s);
    ++a.output_revision;
    observe(&s, VPW_NORMAL, false, a);
    assert(vpw_presented(&s, &f).code == VPW_STALE);
    observe(&s, VPW_NORMAL, false, view(0, 800, 144, 2));
    assert(s.actual.width == 1100 && !s.drawable);
    assert(vpw_begin_frame(&s, &f).code == VPW_NOT_READY);
    observe(&s, VPW_NORMAL, false, a);
    f = frame(&s);
    assert(vpw_presented(&s, &f).code == VPW_OK);
}

static void recreate_and_close(void)
{
    struct vpw_state s;
    vpw_init(&s, 10);
    struct vpw_viewport a = view(1100, 800, 96, 1);
    observe(&s, VPW_NORMAL, false, a);
    struct vpw_frame_token old = frame(&s);
    assert(vpw_recreate(&s, 10).code == VPW_STALE);
    assert(vpw_recreate(&s, 11).code == VPW_OK);
    assert(!s.shown && !s.displayed_valid);
    struct vpw_observation stale = {10, UINT64_MAX, VPW_NORMAL, false, a};
    assert(vpw_observe(&s, &stale).code == VPW_STALE);
    assert(vpw_presented(&s, &old).code == VPW_STALE);
    observe(&s, VPW_NORMAL, false, a);
    struct vpw_frame_token pending = frame(&s);
    assert(vpw_close(&s).actions == (VPW_HIDE | VPW_INVALIDATE_FRAME | VPW_DRAIN));
    assert(vpw_presented(&s, &pending).code == VPW_CLOSED);
    assert(vpw_recreate(&s, 12).code == VPW_CLOSED);
    assert(vpw_begin_frame(&s, &pending).code == VPW_CLOSED);
    assert(observe(&s, VPW_NORMAL, false, a).code == VPW_CLOSED);
    assert(vpw_drained(&s).actions == VPW_DESTROY);
    assert(vpw_drained(&s).code == VPW_STALE);
    assert(vpw_destroyed(&s, 11).code == VPW_OK);
    assert(s.phase == VPW_DESTROYED);
    assert(vpw_destroyed(&s, 11).code == VPW_CLOSED);
    assert(vpw_presented(&s, &pending).code == VPW_CLOSED);
}

static void overflow_and_invalid(void)
{
    struct vpw_state s;
    assert(vpw_init(&s, 0).code == VPW_INVALID);
    vpw_init(&s, 1);
    struct vpw_viewport v = view(800, 600, 96, 1);
    struct vpw_request invalid = {.id = 1, .mode = (enum vpw_mode)99};
    assert(vpw_request(&s, &invalid).code == VPW_INVALID);
    observe(&s, VPW_NORMAL, false, v);
    struct vpw_observation stale = {1, s.observation_serial, VPW_NORMAL, false, v};
    assert(vpw_observe(&s, &stale).code == VPW_STALE);
    struct vpw_frame_token older = frame(&s), newer = frame(&s);
    assert(vpw_presented(&s, &older).code == VPW_STALE);
    assert(vpw_presented(&s, &newer).code == VPW_OK);
    s.epoch = UINT64_MAX;
    invalid = (struct vpw_request){.id = 1, .mode = VPW_FULLSCREEN};
    assert(vpw_request(&s, &invalid).code == VPW_CLOSED);
    assert(s.phase == VPW_CLOSING && !s.frame_pending);
}

int main(void)
{
    startup();
    aba_and_requests();
    minimize_and_dpi();
    recreate_and_close();
    overflow_and_invalid();
    puts("PASS window state: startup, target ordering, ABA, minimize, DPI/output, close, overflow");
    return 0;
}
