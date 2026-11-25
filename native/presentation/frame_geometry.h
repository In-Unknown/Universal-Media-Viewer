#ifndef VIEWER_FRAME_GEOMETRY_H
#define VIEWER_FRAME_GEOMETRY_H
#include <stdint.h>

/* A retained frame is a complete output image, not new-layout source pixels.
 * Fit it without cropping or changing aspect. Values are output pixel edges. */
struct vpf_mapping { double x0, y0, x1, y1, scale; };
int vpf_fit(uint32_t source_w, uint32_t source_h, uint32_t target_w,
            uint32_t target_h, struct vpf_mapping *mapping);
#endif
