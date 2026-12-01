/* Pure geometry for a maximized client that must fill the monitor work area. */
#pragma once

struct vpw_fit_rect { int left, top, right, bottom; };

static inline struct vpw_fit_rect vpw_maximized_outer(
    struct vpw_fit_rect outer, struct vpw_fit_rect client,
    struct vpw_fit_rect work)
{
    struct vpw_fit_rect result = {
        work.left - (client.left - outer.left),
        work.top - (client.top - outer.top),
        work.right + (outer.right - client.right),
        work.bottom + (outer.bottom - client.bottom),
    };
    return result;
}
