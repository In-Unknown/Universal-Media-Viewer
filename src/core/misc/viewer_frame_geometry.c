#include "viewer_frame_geometry.h"
int vpf_fit(uint32_t sw, uint32_t sh, uint32_t tw, uint32_t th,
            struct vpf_mapping *m)
{
    if (!sw || !sh || !tw || !th || !m) return 0;
    double sx=(double)tw/sw, sy=(double)th/sh;
    double scale=sx<sy?sx:sy;
    double w=sw*scale, h=sh*scale;
    *m=(struct vpf_mapping){(tw-w)*.5,(th-h)*.5,(tw+w)*.5,(th+h)*.5,scale};
    return 1;
}
