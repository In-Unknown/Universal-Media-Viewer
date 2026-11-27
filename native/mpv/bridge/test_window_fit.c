#include <assert.h>
#include "viewer_window_fit.h"

static void check(struct vpw_fit_rect outer, struct vpw_fit_rect client,
                  struct vpw_fit_rect work, struct vpw_fit_rect expected)
{
    struct vpw_fit_rect result=vpw_maximized_outer(outer,client,work);
    assert(result.left==expected.left && result.top==expected.top &&
           result.right==expected.right && result.bottom==expected.bottom);
}

int main(void)
{
    /* Screenshot class: visible desktop on the right, window behind taskbar. */
    check((struct vpw_fit_rect){0,0,1905,1055},
          (struct vpw_fit_rect){0,0,1905,1055},
          (struct vpw_fit_rect){0,0,1920,1040},
          (struct vpw_fit_rect){0,0,1920,1040});
    /* Native invisible resize borders must remain outside the client area. */
    check((struct vpw_fit_rect){-8,-8,1928,1048},
          (struct vpw_fit_rect){0,0,1920,1040},
          (struct vpw_fit_rect){0,0,1920,1040},
          (struct vpw_fit_rect){-8,-8,1928,1048});
    /* A secondary monitor can have a nonzero desktop origin. */
    check((struct vpw_fit_rect){1920,0,3825,1055},
          (struct vpw_fit_rect){1920,0,3825,1055},
          (struct vpw_fit_rect){1920,0,3840,1040},
          (struct vpw_fit_rect){1920,0,3840,1040});
}
