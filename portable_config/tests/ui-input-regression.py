"""Real corner drag plus repeated OSC mouse down/up, isolated test player."""
import ctypes as c,json,time
from ctypes import wintypes as wt
from player_session import Player,ROOT
from window_capture import window,u
u.SendMessageW.argtypes=[wt.HWND,wt.UINT,wt.WPARAM,wt.LPARAM];u.SendMessageW.restype=wt.LPARAM
u.PostMessageW.argtypes=[wt.HWND,wt.UINT,wt.WPARAM,wt.LPARAM]
u.SetCursorPos.argtypes=[c.c_int,c.c_int]
u.mouse_event.argtypes=[wt.DWORD,wt.DWORD,wt.DWORD,wt.DWORD,c.c_size_t]
out=ROOT/'portable_config/cache/ui-input-regression';report={}
saved=wt.POINT();u.GetCursorPos(c.byref(saved))
try:
 with Player(out,geometry='1100x800+100+100') as p:
    for kind,media in [('image','portable_config/cache/media-compatibility/alpha.png'),('video','portable_config/cache/player-controls/video.mp4')]:
        p.cmd('loadfile',str(ROOT/media));p.wait(lambda:p.prop('user-data/viewer/mode')==kind)
        w=p.wait(lambda:window(p.proc.pid));u.ShowWindow(w,9)
        u.SetWindowPos(w,None,100,100,1100,800,0x0014);time.sleep(.3)
        before=wt.RECT();u.GetWindowRect(w,c.byref(before))
        x,y=before.right-14,before.bottom-14
        assert u.SendMessageW(w,0x84,0,(x&65535)|((y&65535)<<16))==17
        u.SetCursorPos(x,y);u.mouse_event(2,0,0,0,0);time.sleep(.04)
        for i in range(1,6):u.SetCursorPos(x+12*i,y+8*i);time.sleep(.025)
        u.mouse_event(4,0,0,0,0);time.sleep(.15)
        after=wt.RECT();u.GetWindowRect(w,c.byref(after))
        delta=[after.right-before.right,after.bottom-before.bottom]
        assert delta[0]>25 and delta[1]>15,(kind,delta)
        report[kind+'_drag_delta']=delta
    p.cmd('script-message-to','modernz','osc-visibility','always','yes')
    b=p.wait(lambda:(p.prop('user-data/viewer/control-bounds') or {}).get('file_loop'))
    x,y=round((b['x1']+b['x2'])/2),round((b['y1']+b['y2'])/2)
    p.cmd('mouse',x,y);time.sleep(.15)
    modes=['list','shuffle','single','stop'];latencies=[]
    for n in range(20):
        current=p.prop('user-data/viewer/playback-mode');expected=modes[(modes.index(current)+1)%4]
        begin=time.perf_counter();p.cmd('keydown','MBTN_LEFT');time.sleep(.015);p.cmd('keyup','MBTN_LEFT')
        deadline=time.perf_counter()+.5
        while p.prop('user-data/viewer/playback-mode')!=expected:
            assert time.perf_counter()<deadline,(n,current,expected)
            time.sleep(.002)
        latencies.append((time.perf_counter()-begin)*1000);time.sleep(.025)
    report['mode_click_ms']=latencies
    assert 'Lua error' not in (out/'player.log').read_text(encoding='utf-8',errors='replace')
finally:
    u.mouse_event(4,0,0,0,0);u.SetCursorPos(saved.x,saved.y)
(out/'report.json').write_text(json.dumps(report,indent=2));print(json.dumps(report,indent=2))
