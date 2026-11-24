#define WIN32_LEAN_AND_MEAN
#include <windows.h>
/* A minimized window's icon rectangle is not a drawable client viewport.
   Keep the VO's last real surface rather than rasterizing an icon-sized frame
   which DWM can stretch during restore. All normal resize messages pass through.
   No Lua callback may execute on the window thread. */
static HWND owner;
static WNDPROC previous;
static LPARAM drawable_size;
static volatile LONG installing;
static LRESULT CALLBACK guarded_proc(HWND w,UINT message,WPARAM wp,LPARAM lp) {
    if(message==WM_SIZE) {
        if(wp==SIZE_MINIMIZED) lp=drawable_size;
        else if(LOWORD(lp)>0 && HIWORD(lp)>0) drawable_size=lp;
    }
    return CallWindowProcW(previous,w,message,wp,lp);
}
__declspec(dllexport) int viewer_window_guard_install(HWND w) {
    if(!w||!IsWindow(w))return 0;
    DWORD pid=0;GetWindowThreadProcessId(w,&pid);
    if(pid!=GetCurrentProcessId())return 0;
    if(InterlockedCompareExchange(&installing,1,0)!=0)return 0;
    if(owner==w){InterlockedExchange(&installing,0);return 1;}
    if(owner){InterlockedExchange(&installing,0);return 0;}
    HMODULE self;
    if(!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS|GET_MODULE_HANDLE_EX_FLAG_PIN,
        (LPCWSTR)guarded_proc,&self)){InterlockedExchange(&installing,0);return 0;}
    RECT rect;GetClientRect(w,&rect);drawable_size=MAKELPARAM(rect.right-rect.left,rect.bottom-rect.top);
    previous=(WNDPROC)GetWindowLongPtrW(w,GWLP_WNDPROC);
    SetLastError(0);
    LONG_PTR old=SetWindowLongPtrW(w,GWLP_WNDPROC,(LONG_PTR)guarded_proc);
    if(!old&&GetLastError()){InterlockedExchange(&installing,0);return 0;}
    previous=(WNDPROC)old;owner=w;InterlockedExchange(&installing,0);
    return 1;
}
