"""Item 03: real soft-shadow window follows, hides, and reuses GDI resources."""
import ctypes as c,json,time
from ctypes import wintypes as wt
from player_session import Player,ROOT
u=c.WinDLL('user32')
u.GetWindowThreadProcessId.argtypes=[wt.HWND,c.POINTER(wt.DWORD)]
u.GetClassNameW.argtypes=[wt.HWND,wt.LPWSTR,c.c_int]
u.GetWindowRect.argtypes=[wt.HWND,c.POINTER(wt.RECT)]
u.IsWindowVisible.argtypes=[wt.HWND];u.GetGuiResources.argtypes=[wt.HANDLE,wt.DWORD]
u.SetWindowPos.argtypes=[wt.HWND,wt.HWND,c.c_int,c.c_int,c.c_int,c.c_int,wt.UINT]
out=ROOT/'portable_config/cache/window-shadow'
with Player(out) as p:
    p.cmd('loadfile',str(ROOT/'portable_config/cache/player-controls/video.mp4'))
    p.wait(lambda:(p.prop('user-data/viewer/window-style') or {}).get('shadow'))
    assert p.prop('user-data/viewer/window-style')['backend']=='native-fallback','This probe targets Windows 10 fallback'
    windows={}
    @c.WINFUNCTYPE(wt.BOOL,wt.HWND,wt.LPARAM)
    def enum(w,_):
        pid=wt.DWORD();u.GetWindowThreadProcessId(w,c.byref(pid))
        if pid.value==p.proc.pid:
            name=c.create_unicode_buffer(128);u.GetClassNameW(w,name,128);windows[name.value]=w
        return True
    p.wait(lambda:(u.EnumWindows(enum,0) and 'mpv-viewer-soft-shadow' in windows))
    owner,shadow=windows['mpv'],windows['mpv-viewer-soft-shadow']
    def rect(w):
        r=wt.RECT();u.GetWindowRect(w,c.byref(r));return r.left,r.top,r.right,r.bottom
    time.sleep(.3);before=u.GetGuiResources(int(p.proc._handle),0)
    # SetWindowPos is synchronous: no sleep is allowed before checking alignment.
    a,b=rect(owner),rect(shadow);inset=(a[0]-b[0],a[1]-b[1])
    for i in range(80):
        u.SetWindowPos(owner,None,5000+i*7,100+i*3,0,0,0x0011)
        a,b=rect(owner),rect(shadow)
        assert (a[0]-b[0],a[1]-b[1])==inset,('shadow lag',i,a,b,inset)
    for i in range(24):
        u.SetWindowPos(owner,None,5000+i,100+i,800+i*3,600+i*2,0x0010);time.sleep(.04)
    time.sleep(.2)
    a,b=rect(owner),rect(shadow)
    assert b[0]<a[0] and b[1]<a[1] and b[2]>a[2] and b[3]>a[3],(a,b)
    after=u.GetGuiResources(int(p.proc._handle),0);assert after-before<12,(before,after)
    p.cmd('set_property','fullscreen',True);p.wait(lambda:not u.IsWindowVisible(shadow))
    p.cmd('set_property','fullscreen',False);p.wait(lambda:u.IsWindowVisible(shadow))
    p.cmd('set_property','window-minimized',True);p.wait(lambda:not u.IsWindowVisible(shadow))
    p.cmd('set_property','window-minimized',False);p.wait(lambda:u.IsWindowVisible(shadow))
    report={'owner':a,'shadow':b,'gdi_before':before,'gdi_after_24_resizes':after,'synchronous_moves':80,'fullscreen_minimize_restore':True}
(out/'report.json').write_text(json.dumps(report,indent=2),encoding='utf-8')
print(json.dumps(report,indent=2))
