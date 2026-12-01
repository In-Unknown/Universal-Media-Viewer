"""Check the console thumb and its input section in a real player window."""
import json
import sys
import time
from pathlib import Path
import numpy as np
from PIL import Image
from player_session import Player, ROOT
from window_capture import capture_client, window

out = ROOT/'portable_config/cache/runtime/console-scroll-thumb'
out.mkdir(parents=True, exist_ok=True)
photo = out/'canvas.png'
Image.new('RGB', (1000, 640), (36, 44, 52)).save(photo)
exe = Path(sys.argv[1]) if len(sys.argv)>1 else None
config = ['--config-dir='+str(exe.parent/'portable_config')] if exe else []
with Player(out, geometry='1050x700+30+30', executable=exe, extra_args=config+[str(photo)]) as p:
    p.wait(lambda: p.prop('user-data/viewer/mode')=='image')
    p.cmd('keypress','/')
    p.wait(lambda: p.prop('user-data/mpv/console/open'))
    state=lambda: p.prop('user-data/viewer/console-layout') or {}
    def logs(n):
        p.cmd('script-message-to','console','set-log','commands>',json.dumps(['Row '+str(i) for i in range(n)]))
    logs(120)
    thumb=p.wait(lambda: state().get('thumb'))
    capacity=state()['log_rows']
    logs(capacity)
    p.wait(lambda: state()['log_rows']==capacity and not state().get('thumb'))
    hwnd=window(p.proc.pid)
    time.sleep(.12)
    base=np.asarray(capture_client(hwnd),dtype=int)
    logs(capacity+1)
    large=p.wait(lambda: state().get('thumb'))
    logs(2*(capacity+1))
    p.wait(lambda: state()['thumb']['h']<large['h']*.55)
    small=state()['thumb']
    assert abs(large['h']-2*small['h'])<.1 and small['w']==large['w']
    time.sleep(.12)
    frame=np.asarray(capture_client(hwnd),dtype=int)
    x=round(small['x']+small['w']/2)
    y=round(small['y']+small['h']/2)
    assert abs(frame[y,x]-base[y,x]).max()>30
    p.cmd('mouse',x,y)
    p.cmd('keypress','WHEEL_UP')
    p.wait(lambda: state()['log_offset']>0 and state()['thumb']['y']<small['y'])
    th=state()['thumb']; y=round(th['y']+th['h']/2)
    p.cmd('mouse',x,y);time.sleep(.07)
    p.cmd('keydown','MBTN_LEFT');time.sleep(.07)
    p.cmd('mouse',x,round(state()['top']+2));time.sleep(.07)
    p.cmd('keyup','MBTN_LEFT')
    p.wait(lambda: not state()['overflow_top'] and state()['overflow_bottom'])
    assert state()['log_rows']==capacity
    logs(1)
    p.wait(lambda: state()['log_rows']==1 and not state().get('thumb'))
    p.cmd('keypress','ESC')
    p.wait(lambda: not p.prop('user-data/mpv/console/open'))
    print('PASS exact fit, overflow pixels, proportional height, wheel, drag to top and hide',flush=True)
