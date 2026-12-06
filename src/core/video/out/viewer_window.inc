/* SPDX-License-Identifier: LGPL-2.1-or-later */
/* Included by w32_common.c. Every access runs on its window thread. No Lua
 * timer, HWND polling thread, or VO thread may advance this state machine. */
#include "viewer_window_fit.h"
static void viewer_fit_maximized_client(struct vo_w32_state *w32)
{
    static bool fitting;
    if (fitting || w32->parent || w32->current_fs || !IsZoomed(w32->window) ||
        IsIconic(w32->window)) return;
    MONITORINFO monitor={.cbSize=sizeof(monitor)};
    RECT outer={0}, local={0};POINT origin={0};
    if (!GetMonitorInfoW(MonitorFromWindow(w32->window,MONITOR_DEFAULTTONEAREST),&monitor) ||
        !GetWindowRect(w32->window,&outer) || !GetClientRect(w32->window,&local) ||
        !ClientToScreen(w32->window,&origin)) return;
    RECT client={origin.x,origin.y,origin.x+local.right,origin.y+local.bottom};
    if (EqualRect(&client,&monitor.rcWork)) return;
    struct vpw_fit_rect target=vpw_maximized_outer(
        (struct vpw_fit_rect){outer.left,outer.top,outer.right,outer.bottom},
        (struct vpw_fit_rect){client.left,client.top,client.right,client.bottom},
        (struct vpw_fit_rect){monitor.rcWork.left,monitor.rcWork.top,
                              monitor.rcWork.right,monitor.rcWork.bottom});
    fitting=true;
    SetWindowPos(w32->window,NULL,target.left,target.top,
                 target.right-target.left,target.bottom-target.top,
                 SWP_NOZORDER|SWP_NOACTIVATE|SWP_NOSENDCHANGING);
    fitting=false;
}

static void viewer_window_observe(struct vo_w32_state *w32)
{
    if (!viewer_scene_enabled(w32->vo->global) || !w32->window || w32->parent)
        return;
    struct vpw_state *s = &w32->viewer_window;
    if (s->phase == VPW_CLOSING || s->phase == VPW_DESTROYED)
        return;
    viewer_fit_maximized_client(w32);
    RECT r = {0};
    uint64_t previous_epoch = s->epoch;
    GetClientRect(w32->window, &r);
    bool minimized = IsIconic(w32->window);
    enum vpw_mode mode = w32->current_fs ? VPW_FULLSCREEN :
                        IsZoomed(w32->window) ? VPW_MAXIMIZED : VPW_NORMAL;
    struct vpw_viewport v = {r.right, r.bottom,
                            MPMAX(1, GetDpiForWindow(w32->window)), 1};
    if (!s->desired.id || s->desired.mode != mode ||
        s->desired.minimized != minimized || (!minimized &&
        (s->desired.viewport.width != v.width ||
         s->desired.viewport.height != v.height ||
         s->desired.viewport.dpi != v.dpi))) {
        struct vpw_request request = {.id = s->desired.id + 1, .mode = mode,
            .minimized = minimized, .exact_viewport = !minimized,
            .viewport = v};
        vpw_request(s, &request);
    }
    struct vpw_observation observation = {s->window_id,
        s->observation_serial + 1, mode, minimized, v};
    vpw_observe(s, &observation);
    if (!minimized && previous_epoch != s->epoch && w32->viewer_composition)
        viewer_composition_resize(w32->viewer_composition, v.width, v.height);
    viewer_scene_window_observed(w32->vo->global, s->window_id, s->epoch,
        s->actual.width, s->actual.height, s->actual.dpi,
        s->drawable && !minimized, s->shown);
}

static bool viewer_audio_constraints(struct vo_w32_state *w32, RECT *rect,
                                     WPARAM edge, bool minimum_only)
{
    if (!w32->opts->viewer_audio_window || w32->current_fs ||
        IsZoomed(w32->window) || IsIconic(w32->window)) return false;
    RECT outer, client;
    MONITORINFO mon = {.cbSize=sizeof(mon)};
    if (!GetWindowRect(w32->window,&outer) || !GetClientRect(w32->window,&client) ||
        !GetMonitorInfoW(MonitorFromWindow(w32->window,MONITOR_DEFAULTTONEAREST),&mon))
        return false;
    const double aspect=66.0/47.0;
    int ew=rect_w(outer)-rect_w(client), eh=rect_h(outer)-rect_h(client);
    int maxw=rect_w(mon.rcWork)-ew, maxh=rect_h(mon.rcWork)-eh;
    if (maxw<=0 || maxh<=0) return false;
    int min_h=lround(fmin(752.0*GetDpiForWindow(w32->window)/96.0,
                         fmin(maxh,maxw/aspect)));
    int cw=rect_w(*rect)-ew, ch=rect_h(*rect)-eh;
    if (minimum_only) ch=min_h;
    else if (edge!=WMSZ_TOP && edge!=WMSZ_BOTTOM) ch=lround(cw/aspect);
    ch=MPCLAMP(ch,min_h,MPMIN(maxh,(int)(maxw/aspect)));
    int width=lround(ch*aspect)+ew, height=ch+eh;
    if (edge==WMSZ_LEFT || edge==WMSZ_TOPLEFT || edge==WMSZ_BOTTOMLEFT)
        rect->left=rect->right-width;
    else rect->right=rect->left+width;
    if (edge==WMSZ_TOP || edge==WMSZ_TOPLEFT || edge==WMSZ_TOPRIGHT)
        rect->top=rect->bottom-height;
    else rect->bottom=rect->top+height;
    return true;
}

static void viewer_audio_fit(struct vo_w32_state *w32)
{
    RECT r;
    if (!GetWindowRect(w32->window,&r) ||
        !viewer_audio_constraints(w32,&r,WMSZ_BOTTOMRIGHT,false)) return;
    RECT before;GetWindowRect(w32->window,&before);
    if (EqualRect(&r,&before)) return;
    SetWindowPos(w32->window,NULL,r.left,r.top,rect_w(r),rect_h(r),
                 SWP_NOZORDER|SWP_NOACTIVATE);
}

struct viewer_window_present {
    struct vo_w32_state *w32;
    struct viewer_scene_frame *scene;
    bool (*submit)(void *);
    void *opaque;
    int width, height;
    void *swapchain;
    const float *background;
    bool result;
};

static void viewer_window_present_on_owner(void *opaque)
{
    struct viewer_window_present *p = opaque;
    struct vo_w32_state *w32 = p->w32;
    viewer_window_observe(w32);
    struct vpw_state *s = &w32->viewer_window;
    if (s->phase == VPW_CLOSING || s->phase == VPW_DESTROYED ||
        !s->drawable || s->actual_minimized ||
        s->actual.width != p->width || s->actual.height != p->height)
        return;
    struct vpw_frame_token token;
    if (vpw_begin_frame(s, &token).code != VPW_OK)
        return;
    /* Check under a short lock, never hold the scene mutex over blocking
     * Present/vsync. The owner serializes window geometry, and the complete
     * output is immutable. If a new file arrives during Present, this remains
     * a valid retained old frame; the final acknowledgement rejects its epoch. */
    if (p->scene && !viewer_scene_frame_current(p->scene))
        return;
    bool submitted = p->submit(p->opaque);
    if (submitted)
        submitted = viewer_composition_submit(&w32->viewer_composition,
            w32->window, p->swapchain, p->width, p->height, p->background, !s->shown);
    bool current = p->scene && submitted && viewer_scene_present(p->scene);
    p->result = submitted && (!p->scene || current);
    if (!current)
        return; // a fallback cannot unlock the initial window
    struct vpw_result result = vpw_presented(s, &token);
    if (result.actions & VPW_SHOW) {
        // The complete first scene is already committed. Reveal its pixels
        // immediately; restore the user's transition policy for later moves.
        // This attribute is write-only. A new UMV HWND starts with it off.
        BOOL disable = TRUE;
        bool restore = !w32->opts->window_minimized &&
            SUCCEEDED(DwmSetWindowAttribute(w32->window, DWMWA_TRANSITIONS_FORCEDISABLED,
                                             &disable, sizeof(disable)));
        if (w32->opts->window_minimized)
            ShowWindow(w32->window, SW_SHOWMINNOACTIVE);
        else if (w32->opts->focus_on) {
            // Consume the Shell foreground grant on the owning GUI thread
            // while still hidden. Reveal and raise the committed scene together.
            SetForegroundWindow(w32->window);
            SetWindowPos(w32->window, HWND_TOP, 0, 0, 0, 0,
                         SWP_SHOWWINDOW | SWP_NOMOVE | SWP_NOSIZE | SWP_NOOWNERZORDER);
        } else
            SetWindowPos(w32->window, NULL, 0, 0, 0, 0,
                SWP_SHOWWINDOW|SWP_NOACTIVATE|SWP_NOMOVE|SWP_NOSIZE|SWP_NOZORDER);
        viewer_window_observe(w32);
        if (restore) {
            DwmFlush();
            disable = FALSE;
            DwmSetWindowAttribute(w32->window, DWMWA_TRANSITIONS_FORCEDISABLED,
                                  &disable, sizeof(disable));
        }
    }
}

bool vo_w32_viewer_present(struct vo *vo, int width, int height,
                          struct viewer_scene_frame *scene,
                          bool (*submit)(void *), void *opaque,
                          void *swapchain, const float background[4])
{
    if (!vo->w32 || vo->w32->parent)
        return false;
    struct viewer_window_present p = {vo->w32, scene, submit, opaque,
                                      width, height, swapchain, background, false};
    mp_dispatch_run(vo->w32->dispatch, viewer_window_present_on_owner, &p);
    return p.result;
}
