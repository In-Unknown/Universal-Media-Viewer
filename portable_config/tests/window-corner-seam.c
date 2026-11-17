/* Check the actual GDI clipping region against the generated shadow alpha. */
#include "../windows/viewer-window-style.c"
#include <stdio.h>
int main(void){
    WNDCLASSW wc={0};wc.lpfnWndProc=DefWindowProcW;wc.hInstance=GetModuleHandleW(NULL);wc.lpszClassName=L"mpv-corner-seam-test";
    RegisterClassW(&wc);
    HWND w=CreateWindowW(wc.lpszClassName,L"",WS_POPUP|WS_VISIBLE,-10000,-10000,800,600,NULL,NULL,wc.hInstance,NULL);
    if(!w)return 2;
    owner=w;native_corners=0;module_handle=wc.hInstance;
    WNDCLASSW sc={0};sc.lpfnWndProc=shadow_proc;sc.hInstance=wc.hInstance;sc.lpszClassName=L"mpv-viewer-soft-shadow";RegisterClassW(&sc);
    int checked=0,failures=0;
    for(int n=0;n<3;n++){
        int width=800+n*73,height=600+n*41;
        SetWindowPos(w,NULL,-10000,-10000,width,height,SWP_NOACTIVATE|SWP_NOZORDER);update();
        HRGN region=CreateRectRgn(0,0,0,0);GetWindowRgn(w,region);
        int dpi=GetDpiForWindow(w),margin=MulDiv(24,dpi,96),radius=MulDiv(10,dpi,96);
        for(int corner=0;corner<4;corner++)for(int y=0;y<radius+2;y++)for(int x=0;x<radius+2;x++){
            int px=(corner&1)?width-1-x:x,py=(corner&2)?height-1-y:y;
            double distance=round_distance(px+.5,py+.5,width,height,radius);
            if(!PtInRegion(region,px,py)&&distance<=1){
                BYTE alpha=((BYTE*)bits)[((size_t)(py+margin)*bmp_w+px+margin)*4+3];
                checked++;if(alpha<40)failures++;
            }
        }
        DeleteObject(region);
    }
    DestroyWindow(shadow);shadow=NULL;DestroyWindow(w);owner=NULL;release_surface();
    printf("Corner boundary pixels: %d; exposed/light seams: %d\n",checked,failures);
    return checked>0&&failures==0?0:1;
}
