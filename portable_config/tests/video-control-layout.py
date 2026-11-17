"""Original three groups must survive responsive priority hiding."""
import ctypes as c,json,time
from ctypes import wintypes as wt
from player_session import Player,ROOT
u=c.WinDLL('user32')
u.GetWindowThreadProcessId.argtypes=[wt.HWND,c.POINTER(wt.DWORD)]
u.GetClassNameW.argtypes=[wt.HWND,wt.LPWSTR,c.c_int]
u.SetWindowPos.argtypes=[wt.HWND,wt.HWND,c.c_int,c.c_int,c.c_int,c.c_int,wt.UINT]
priority=['play_pause','vol_ctrl','playlist_next','playlist_prev','fullscreen','info','speed']
extras=['playlist','audio_track','sub_track','jump_backward','jump_forward','file_loop','screenshot','ontop','chapter_prev','chapter_next','download','cache_info']
out=ROOT/'portable_config/cache/video-control-layout'
report={}
with Player(out) as p:
    p.cmd('loadfile',str(ROOT/'portable_config/cache/player-controls/video.mp4'))
    p.wait(lambda:p.prop('user-data/viewer/mode')=='video')
    p.cmd('script-message-to','modernz','osc-visibility','always','yes')
    windows=[]
    @c.WINFUNCTYPE(wt.BOOL,wt.HWND,wt.LPARAM)
    def enum(w,_):
        pid=wt.DWORD();u.GetWindowThreadProcessId(w,c.byref(pid))
        if pid.value==p.proc.pid:
            name=c.create_unicode_buffer(128);u.GetClassNameW(w,name,128)
            if name.value=='mpv':windows.append(w)
        return True
    u.EnumWindows(enum,0);assert windows
    for width in [1600,1080,720,460,300,180]:
        u.SetWindowPos(windows[0],None,0,0,width,700,0x0016)
        time.sleep(.2);p.cmd('script-message-to','modernz','osc-show');time.sleep(.1)
        data=p.prop('user-data/viewer/control-bounds');w=p.prop('osd-width')
        def center(name):return (data[name]['x1']+data[name]['x2'])/2
        assert 'play_pause' in data and abs(center('play_pause')-w/2)<1,(width,data)
        shown=[n for n in priority if n in data]
        assert shown==priority[:len(shown)],(width,shown)
        boxes=sorted((data[n]['x1'],data[n]['x2'],n) for n in priority+extras if n in data)
        assert all(b[0]>=a[1] for a,b in zip(boxes,boxes[1:])),(width,boxes)
        assert boxes[0][0]>=0 and boxes[-1][1]<=w,(width,boxes,w)
        if width>=1080:
            assert center('vol_ctrl')<w*.25,(width,center('vol_ctrl'),w)
            assert center('fullscreen')>w*.9,(width,center('fullscreen'),w)
            assert center('speed')>center('play_pause')
        report[width]={'osd_width':w,'priority_visible':shown,'bounds':{n:data[n] for n in priority+extras if n in data}}
        if width in [1600,460]:p.cmd('screenshot-to-file',str(out/f'width-{width}.png'),'window')
(out/'report.json').write_text(json.dumps(report,indent=2),encoding='utf-8')
print('PASS left/center/right anchors, centered play, priority hiding, no collisions at 6 widths')
