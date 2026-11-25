/* SPDX-License-Identifier: LGPL-2.1-or-later */
#ifndef MPV_VIEWER_COMPOSITION_H
#define MPV_VIEWER_COMPOSITION_H
#include <stdbool.h>
#ifdef __cplusplus
extern "C" {
#endif
struct viewer_composition;
bool viewer_composition_submit(struct viewer_composition **, void *hwnd,
    void *swapchain, int width, int height, const float background[4], bool initial);
bool viewer_composition_resize(struct viewer_composition *, int width, int height);
void viewer_composition_destroy(struct viewer_composition **);
#ifdef __cplusplus
}
#endif
#endif
