#define WIN32_LEAN_AND_MEAN
#define _WIN32_WINNT 0x0A00
#include <windows.h>
#include <dwmapi.h>
#include <math.h>
/* Windows 10 has no DWMWA_WINDOW_CORNER_PREFERENCE. Keep its fallback on
   the owning window thread; never call Lua from a WndProc. */
static HWND owner,shadow;
static WNDPROC previous;
static LONG expanded;
static int native_corners,region_w,region_h,bmp_w,bmp_h,bmp_dpi,updating;
static HBITMAP bitmap;
static HDC memory;
static void *bits;
static void release_surface(void){
    if(memory){DeleteDC(memory);memory=NULL;}
    if(bitmap){DeleteObject(bitmap);bitmap=NULL;}
    bits=NULL;bmp_w=bmp_h=0;
}
static HMODULE module_handle;
static const UINT_PTR timer_id=0xC0DE70;
static LRESULT CALLBACK shadow_proc(HWND w,UINT m,WPARAM a,LPARAM b){
    if(m==WM_NCHITTEST)return HTTRANSPARENT;
    if(m==WM_MOUSEACTIVATE)return MA_NOACTIVATE;
    return DefWindowProcW(w,m,a,b);
}
static double round_distance(double x,double y,double w,double h,double radius){
    double qx=fabs(x-w*.5)-(w*.5-radius),qy=fabs(y-h*.5)-(h*.5-radius);
    double dx=fmax(qx,0),dy=fmax(qy,0);
    return sqrt(dx*dx+dy*dy)+fmin(fmax(qx,qy),0)-radius;
}
static void update_impl(void){
    if(!owner||!IsWindow(owner))return;
    if(!native_corners&&!shadow){
        shadow=CreateWindowExW(WS_EX_LAYERED|WS_EX_TRANSPARENT|WS_EX_TOOLWINDOW|WS_EX_NOACTIVATE,L"mpv-viewer-soft-shadow",L"",WS_POPUP,0,0,0,0,NULL,NULL,module_handle,NULL);
        memory=CreateCompatibleDC(NULL);
    }
    int hide=InterlockedCompareExchange(&expanded,0,0)||IsZoomed(owner)||IsIconic(owner)||!IsWindowVisible(owner);
    RECT r;GetWindowRect(owner,&r);int w=r.right-r.left,h=r.bottom-r.top;
    if(!native_corners){
        if(hide){if(region_w){SetWindowRgn(owner,NULL,TRUE);region_w=region_h=0;}}
        else if(w!=region_w||h!=region_h){int radius=MulDiv(10,GetDpiForWindow(owner),96);HRGN region=CreateRoundRectRgn(0,0,w+1,h+1,radius*2,radius*2);if(SetWindowRgn(owner,region,TRUE)){region_w=w;region_h=h;}else DeleteObject(region);}
    }
    if(!shadow)return;
    if(hide){ShowWindow(shadow,SW_HIDE);return;}
    int dpi=GetDpiForWindow(owner);
    int margin=MulDiv(24,dpi,96),offset=margin/4;
    int bw=w+margin*2,bh=h+margin*2;
    if(bw<1||bh<1||bw>16384||bh>16384)return;
    int changed=!bitmap||bw!=bmp_w||bh!=bmp_h||dpi!=bmp_dpi;
    if(changed){
        if(bitmap){DeleteDC(memory);DeleteObject(bitmap);memory=CreateCompatibleDC(NULL);}
        BITMAPINFO bi={0};bi.bmiHeader.biSize=sizeof(BITMAPINFOHEADER);bi.bmiHeader.biWidth=bw;bi.bmiHeader.biHeight=-bh;bi.bmiHeader.biPlanes=1;bi.bmiHeader.biBitCount=32;
        bitmap=CreateDIBSection(memory,&bi,DIB_RGB_COLORS,&bits,NULL,0);if(!bitmap)return;SelectObject(memory,bitmap);bmp_w=bw;bmp_h=bh;bmp_dpi=dpi;
        ZeroMemory(bits,(size_t)bw*bh*4);
        double sigma=margin*.40,radius=MulDiv(10,dpi,96);
        for(int y=0;y<bh;y++)for(int x=0;x<bw;x++){
            // A signed rounded-rectangle distance produces a soft continuous falloff.
            if(x==margin+(int)radius&&y>=margin&&y<margin+h){x=margin+w-(int)radius-1;continue;}
            double inner=round_distance(x+.5-margin,y+.5-margin,w,h,radius);
            /* GDI regions are integer rasterized and do not match an SDF
               exactly. Underlap the opaque owner instead of exposing a bright
               desktop seam between two independently rasterized contours. */
            double outside=fmax(0,fmin(1,inner+2.5));
            if(outside<=0)continue;
            double distance=round_distance(x+.5-margin,y+.5-margin-offset,w,h,radius);
            double a=.25*exp(-fmax(0,distance)*fmax(0,distance)/(2*sigma*sigma))*outside;
            ((BYTE*)bits)[((size_t)y*bw+x)*4+3]=(BYTE)(255*a+.5);
        }
    }
    POINT pos={r.left-margin,r.top-margin},src={0,0};SIZE size={bw,bh};BLENDFUNCTION blend={AC_SRC_OVER,0,255,AC_SRC_ALPHA};
    if(changed)UpdateLayeredWindow(shadow,NULL,&pos,&size,memory,&src,0,&blend,ULW_ALPHA);
    SetWindowPos(shadow,owner,pos.x,pos.y,bw,bh,SWP_NOACTIVATE|SWP_SHOWWINDOW);
}
static void update(void){
    // SetWindowRgn can synchronously reenter the owner procedure.
    if(updating)return;
    updating=1;update_impl();updating=0;
}
static LRESULT CALLBACK window_proc(HWND w,UINT m,WPARAM a,LPARAM b){
    if(m==WM_NCHITTEST&&!InterlockedCompareExchange(&expanded,0,0)&&!IsZoomed(w)&&!IsIconic(w)){
        RECT r;GetWindowRect(w,&r);
        int x=(short)LOWORD(b),y=(short)HIWORD(b);
        int corner=MulDiv(16,GetDpiForWindow(w),96);
        if(x>=r.left&&x<r.right&&y>=r.top&&y<r.bottom){
            int left=x<r.left+corner,right=x>=r.right-corner;
            int top=y<r.top+corner,bottom=y>=r.bottom-corner;
            // mpv's tiny border intersects the clipped-away rounded corner.
            // Keep diagonal resize reachable inside the visible window region.
            if(bottom&&right)return HTBOTTOMRIGHT;
            if(bottom&&left)return HTBOTTOMLEFT;
            if(top&&right)return HTTOPRIGHT;
            if(top&&left)return HTTOPLEFT;
        }
    }
    LRESULT result=CallWindowProcW(previous,w,m,a,b);
    if(m==WM_WINDOWPOSCHANGED||m==WM_SIZE||m==WM_SHOWWINDOW||m==WM_DPICHANGED||m==WM_ACTIVATE){
        if(shadow&&(IsIconic(w)||InterlockedCompareExchange(&expanded,0,0)))ShowWindow(shadow,SW_HIDE);
        // Complete position changes in this window-thread dispatch. Delaying
        // them one timer tick leaves a detached shadow during fast dragging.
        update();
    }else if(m==WM_TIMER&&a==timer_id){KillTimer(w,timer_id);update();}
    else if(m==WM_NCDESTROY){KillTimer(w,timer_id);if(shadow)DestroyWindow(shadow);shadow=NULL;owner=NULL;release_surface();region_w=region_h=0;}
    return result;
}
__declspec(dllexport) int viewer_window_style(HWND w,int is_expanded){
    DWORD pid=0;GetWindowThreadProcessId(w,&pid);if(pid!=GetCurrentProcessId())return 0;
    if(owner!=w){
        HMODULE self;if(!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS|GET_MODULE_HANDLE_EX_FLAG_PIN,(LPCWSTR)window_proc,&self))return 0;
        int round=2;native_corners=SUCCEEDED(DwmSetWindowAttribute(w,33,&round,4));
        previous=(WNDPROC)GetWindowLongPtrW(w,GWLP_WNDPROC);SetLastError(0);
        LONG_PTR old=SetWindowLongPtrW(w,GWLP_WNDPROC,(LONG_PTR)window_proc);if(!old&&GetLastError())return 0;previous=(WNDPROC)old;owner=w;
        if(!native_corners){
            WNDCLASSW wc={0};wc.lpfnWndProc=shadow_proc;wc.hInstance=self;wc.lpszClassName=L"mpv-viewer-soft-shadow";RegisterClassW(&wc);
            module_handle=self;
        }
    }
    InterlockedExchange(&expanded,is_expanded);
    if(native_corners){int round=is_expanded?1:2;DwmSetWindowAttribute(w,33,&round,4);int policy=is_expanded?1:2;DwmSetWindowAttribute(w,2,&policy,4);MARGINS edge={1,1,1,1};if(is_expanded)ZeroMemory(&edge,sizeof(edge));DwmExtendFrameIntoClientArea(w,&edge);}
    PostMessageW(w,WM_TIMER,timer_id,0);return native_corners?2:1;
}
