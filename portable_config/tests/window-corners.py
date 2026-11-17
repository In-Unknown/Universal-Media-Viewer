"""Item 27: inspect real window clipping through audio/image and fullscreen."""
import ctypes as c,json,time
from ctypes import wintypes as wt
from player_session import Player,ROOT
u,g=c.WinDLL('user32'),c.WinDLL('gdi32')
u.GetWindowThreadProcessId.argtypes=[wt.HWND,c.POINTER(wt.DWORD)]
u.GetClassNameW.argtypes=[wt.HWND,wt.LPWSTR,c.c_int]
u.GetWindowRect.argtypes=[wt.HWND,c.POINTER(wt.RECT)]
u.GetWindowRgn.argtypes=[wt.HWND,wt.HANDLE]
u.SetWindowPos.argtypes=[wt.HWND,wt.HWND,c.c_int,c.c_int,c.c_int,c.c_int,wt.UINT]
g.CreateRectRgn.restype=wt.HANDLE
g.PtInRegion.argtypes=[wt.HANDLE,c.c_int,c.c_int]
g.DeleteObject.argtypes=[wt.HANDLE]
out=ROOT/'portable_config/cache/window-corners'
report=[]
with Player(out) as p:
    for media,mode in [(ROOT/'portable_config/cache/media-compatibility/cover.mp3','audio'),(ROOT/'portable_config/cache/media-compatibility/jpeg-q85.jpg','image'),(ROOT/'portable_config/cache/player-controls/video.mp4','video')]:
        if not media.exists() and mode=='image':
            from PIL import Image
            media=out/'image.png';Image.new('RGB',(480,320),'#6688aa').save(media)
        p.cmd('loadfile',str(media));p.wait(lambda:p.prop('user-data/viewer/mode')==mode)
        p.wait(lambda:(p.prop('user-data/viewer/window-style') or {}).get('rounded'))
        windows={}
        @c.WINFUNCTYPE(wt.BOOL,wt.HWND,wt.LPARAM)
        def enum(w,_):
            pid=wt.DWORD();u.GetWindowThreadProcessId(w,c.byref(pid))
            if pid.value==p.proc.pid:
                name=c.create_unicode_buffer(128);u.GetClassNameW(w,name,128);windows[name.value]=w
            return True
        u.EnumWindows(enum,0);w=windows['mpv']
        def clipped():
            region=g.CreateRectRgn(0,0,0,0);r=wt.RECT();u.GetWindowRect(w,c.byref(r))
            result=u.GetWindowRgn(w,region);width,height=r.right-r.left,r.bottom-r.top
            corners=[bool(g.PtInRegion(region,x,y)) for x,y in [(0,0),(width-1,0),(0,height-1),(width-1,height-1)]]
            center=bool(g.PtInRegion(region,width//2,height//2));g.DeleteObject(region)
            return result>0 and not any(corners) and center
        if p.prop('user-data/viewer/window-style')['backend']=='native-fallback':
            p.wait(clipped)
            for width,height in [(800,600),(1000,700),(900,650)]:
                u.SetWindowPos(w,None,0,0,width,height,0x0016);time.sleep(.06)
            p.wait(clipped)
        p.cmd('set_property','fullscreen',True)
        p.wait(lambda:p.prop('user-data/viewer/window-style')['rounded']==False)
        p.cmd('set_property','fullscreen',False)
        p.wait(lambda:p.prop('user-data/viewer/window-style')['rounded']==True)
        if p.prop('user-data/viewer/window-style')['backend']=='native-fallback':p.wait(clipped)
        report.append({'mode':mode,'backend':p.prop('user-data/viewer/window-style')['backend'],'four_corners':True,'resize_and_fullscreen_restore':True})
(out/'report.json').write_text(json.dumps(report,indent=2),encoding='utf-8')
print(json.dumps(report,indent=2))
