#define WIN32_LEAN_AND_MEAN
#define _WIN32_WINNT 0x0A00
#include <windows.h>
#include <math.h>

/* All callbacks are native and execute on mpv's window thread. No Lua callback
   crosses threads. Only this process's one mpv window can be configured. */
static HWND owner;
static WNDPROC previous;
static volatile LONG enabled;
static const double aspect=66.0/47.0;
typedef struct { int extra_w,extra_h,min_w,min_h; RECT work; } Limits;
static int rounded(double n) { return (int)floor(n+0.5); }
static Limits limits(HWND w) {
    RECT wr,cr;GetWindowRect(w,&wr);GetClientRect(w,&cr);
    MONITORINFO mon={0};mon.cbSize=sizeof(mon);GetMonitorInfoW(MonitorFromWindow(w,MONITOR_DEFAULTTONEAREST),&mon);
    Limits l={wr.right-wr.left-cr.right,wr.bottom-wr.top-cr.bottom,0,0,mon.rcWork};
    double scale=GetDpiForWindow(w)/96.0;
    int available_w=mon.rcWork.right-mon.rcWork.left-l.extra_w;
    int available_h=mon.rcWork.bottom-mon.rcWork.top-l.extra_h;
    l.min_h=rounded(752*scale);
    if(l.min_h>available_h)l.min_h=available_h;
    if(l.min_h*aspect>available_w)l.min_h=(int)(available_w/aspect);
    l.min_w=rounded(l.min_h*aspect);
    return l;
}
static void constrain(HWND w,RECT *r,WPARAM edge) {
    Limits l=limits(w);
    int cw=r->right-r->left-l.extra_w,ch=r->bottom-r->top-l.extra_h;
    if(edge==WMSZ_TOP||edge==WMSZ_BOTTOM)cw=rounded(ch*aspect);
    else ch=rounded(cw/aspect);
    if(cw<l.min_w||ch<l.min_h){cw=l.min_w;ch=l.min_h;}
    int width=cw+l.extra_w,height=ch+l.extra_h;
    if(edge==WMSZ_LEFT||edge==WMSZ_TOPLEFT||edge==WMSZ_BOTTOMLEFT)r->left=r->right-width;
    else r->right=r->left+width;
    if(edge==WMSZ_TOP||edge==WMSZ_TOPLEFT||edge==WMSZ_TOPRIGHT)r->top=r->bottom-height;
    else r->bottom=r->top+height;
}
static LRESULT CALLBACK sizing_proc(HWND w,UINT message,WPARAM wp,LPARAM lp) {
    WNDPROC original=previous;
    if(InterlockedCompareExchange(&enabled,0,0)==1&&!IsZoomed(w)&&!IsIconic(w)) {
        if(message==WM_GETMINMAXINFO) {
            LRESULT result=CallWindowProcW(original,w,message,wp,lp);
            Limits l=limits(w);MINMAXINFO *info=(MINMAXINFO*)lp;
            info->ptMinTrackSize.x=l.min_w+l.extra_w;info->ptMinTrackSize.y=l.min_h+l.extra_h;
            return result;
        }
        if(message==WM_SIZING) {constrain(w,(RECT*)lp,wp);return TRUE;}
    }
    return CallWindowProcW(original,w,message,wp,lp);
}
__declspec(dllexport) int viewer_audio_window_mode(HWND w,int mode) {
    if(!w||!IsWindow(w))return 0;
    DWORD pid=0;GetWindowThreadProcessId(w,&pid);if(pid!=GetCurrentProcessId())return 0;
    if(owner!=w) {
        if(!mode)return 1;
        HMODULE self;
        /* Pin the native callback until process exit, even if Lua shuts down. */
        if(!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS|GET_MODULE_HANDLE_EX_FLAG_PIN,(LPCWSTR)sizing_proc,&self))return 0;
        previous=(WNDPROC)GetWindowLongPtrW(w,GWLP_WNDPROC);
        SetLastError(0);LONG_PTR old=SetWindowLongPtrW(w,GWLP_WNDPROC,(LONG_PTR)sizing_proc);
        if(!old&&GetLastError())return 0;
        previous=(WNDPROC)old;owner=w;
    }
    InterlockedExchange(&enabled,mode);
    return 1;
}
__declspec(dllexport) int viewer_audio_window_fit(HWND w) {
    if(w!=owner||InterlockedCompareExchange(&enabled,0,0)!=1||IsZoomed(w)||IsIconic(w))return 0;
    RECT before,r;GetWindowRect(w,&before);r=before;constrain(w,&r,WMSZ_BOTTOMRIGHT);
    Limits l=limits(w);
    int width=r.right-r.left,height=r.bottom-r.top;
    int maxw=l.work.right-l.work.left-l.extra_w,maxh=l.work.bottom-l.work.top-l.extra_h;
    if(width-l.extra_w>maxw||height-l.extra_h>maxh){
        int ch=(int)fmin(maxh,maxw/aspect);height=ch+l.extra_h;width=rounded(ch*aspect)+l.extra_w;
    }
    int x=r.left,y=r.top;
    if(x+width>l.work.right)x=l.work.right-width;
    if(y+height>l.work.bottom)y=l.work.bottom-height;
    if(x<l.work.left)x=l.work.left;
    if(y<l.work.top)y=l.work.top;
    if(width==before.right-before.left&&height==before.bottom-before.top&&x==before.left&&y==before.top)return 1;
    return SetWindowPos(w,0,x,y,width,height,SWP_NOZORDER|SWP_NOACTIVATE);
}
