#include "viewer_frame_geometry.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>

int main(void)
{
    const uint32_t sizes[]={1,50,314,752,1080,1504,2112,2160,3840,16384,UINT32_MAX};
    struct vpf_mapping m;
    assert(!vpf_fit(0,100,100,100,&m));
    assert(!vpf_fit(100,100,100,0,&m));
    assert(!vpf_fit(100,100,100,100,0));
    for (unsigned a=0;a<sizeof(sizes)/sizeof(*sizes);a++)
    for (unsigned b=0;b<sizeof(sizes)/sizeof(*sizes);b++)
    for (unsigned c=0;c<sizeof(sizes)/sizeof(*sizes);c++)
    for (unsigned d=0;d<sizeof(sizes)/sizeof(*sizes);d++) {
        uint32_t sw=sizes[a],sh=sizes[b],tw=sizes[c],th=sizes[d];
        assert(vpf_fit(sw,sh,tw,th,&m));
        assert(isfinite(m.scale)&&m.scale>0);
        assert(m.x0>=-1e-6&&m.y0>=-1e-6&&m.x1<=tw+1e-6&&m.y1<=th+1e-6);
        assert(fabs((m.x1-m.x0)-sw*m.scale)<=1e-6);
        assert(fabs((m.y1-m.y0)-sh*m.scale)<=1e-6);
        assert(fabs(m.x0+m.x1-tw)<=1e-6);
        assert(fabs(m.y0+m.y1-th)<=1e-6);
    }
    puts("PASS complete-frame aspect/containment mapping (14641 size combinations)");
    return 0;
}
