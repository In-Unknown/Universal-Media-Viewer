"""Desktop regression. Only click verified synthetic-player HWNDs."""
import ctypes as c
from ctypes import wintypes as w
from pathlib import Path
import subprocess
import sys
import time
import numpy as np
from PIL import Image, ImageGrab
from player_session import Player, ROOT
from window_capture import u, window

u.WindowFromPoint.argtypes = [w.POINT]
u.WindowFromPoint.restype = w.HWND
u.GetWindow.argtypes = [w.HWND,w.UINT]
u.GetWindow.restype = w.HWND
out = ROOT / 'portable_config/cache/menu-audio-input'
out.mkdir(parents=True,exist_ok=True)
cover = out/'cover.jpg'
Image.new('RGB',(360,360),(245,45,180)).save(cover)
media = out/'covered.mp3'
subprocess.run(['ffmpeg','-loglevel','error','-y','-f','lavfi','-i','sine=duration=60','-i',str(cover),
                '-map','0:a','-map','1:v','-c:v','copy','-disposition:v','attached_pic',str(media)],check=True)

def classname(hwnd):
    buf=c.create_unicode_buffer(128)
    u.GetClassNameW(hwnd,buf,128)
    return buf.value

def click(x,y,expected,right=False):
    pt=w.POINT(round(x),round(y))
    assert u.WindowFromPoint(pt)==expected, ('unexpected target',classname(u.WindowFromPoint(pt)))
    u.SetCursorPos(pt.x,pt.y)
    time.sleep(.08)
    assert u.WindowFromPoint(pt)==expected
    u.mouse_event(8 if right else 2,0,0,0,0)
    u.mouse_event(16 if right else 4,0,0,0,0)

def patch(x,y):
    x,y=round(x),round(y)
    return np.asarray(ImageGrab.grab(bbox=(x-2,y-1,x+3,y+2),include_layered_windows=True),dtype=int)

previous=w.POINT()
u.GetCursorPos(c.byref(previous))
installed=Path(sys.argv[1]) if len(sys.argv)>1 else None
args=['--idle=no','--pause=no','--focus-on=open','--script-opts=viewer_lifecycle-allow_idle=no']
if installed:
    args.append('--config-dir='+str(installed.parent/'portable_config'))
try:
    with Player(out/'player',geometry='1100x760+40+40',executable=installed,extra_args=args+[str(media)]) as p:
        hwnd=p.wait(lambda: window(p.proc.pid))
        audio=lambda: p.prop('user-data/viewer/audio-layout') or {}
        p.wait(lambda: audio().get('cover'),timeout=20)
        p.wait(lambda: (p.prop('time-pos') or 0)>1)
        p.cmd('set','pause','yes')
        assert u.SetWindowPos(hwnd,-1,40,40,0,0,0x0041)
        u.SetForegroundWindow(hwnd)
        time.sleep(.25)
        a=audio()
        root=w.POINT()
        u.ClientToScreen(hwnd,c.byref(root))
        cx,cy=a['record']['x'],a['record']['y']
        bar=a['content_bottom']
        p.cmd('seek',75,'absolute-percent+exact')
        time.sleep(.35)
        left,top=root.x,root.y
        menu=lambda: (p.prop('user-data/viewer/context-menu-layout') or {}).get('panels',[])
        def play_button():
            return next(b for b in audio()['buttons'] if b['name'] in ('play','pause'))
        for name,ax,ay,tx,ty in [('cover',cx-50,cy-50,cx+20,cy),('seek',cx-50,bar-55,cx+20,bar),
                                 ('overhang',a['width']-40,95,a['width']+14,125)]:
            if name=='seek':
                # Read current geometry: audio can finish its initial fit after
                # the cover interaction, making the initial footer point stale.
                current=audio();bar=current['content_bottom']
                tx=current['width']*.5;ty=bar;ax=tx-50;ay=bar-55
                root.x=root.y=0;u.ClientToScreen(hwnd,c.byref(root));left,top=root.x,root.y
            baseline=patch(left+tx,top+ty) if name!='overhang' else None
            click(left+ax,top+ay,hwnd,right=True)
            panel=p.wait(menu)[0]
            pt=w.POINT(round(left+tx),round(top+ty))
            popup=u.WindowFromPoint(pt)
            assert classname(popup)=='UMV.AssMenu' and u.GetWindow(popup,4)==hwnd,name
            assert not u.IsHungAppWindow(hwnd) and not u.IsHungAppWindow(popup)
            if baseline is not None:
                time.sleep(.15)
                diff=abs(patch(pt.x,pt.y)-baseline).max()
                assert diff>12,(name,'no presented change',diff)
            before=p.prop('pause')
            click(left+panel['x']+55,top+panel['items'][0]['y']+panel['row']/2,popup)
            p.wait(lambda: not menu() and p.prop('pause')!=before)
            b=play_button()
            click(left+b['x']+b['w']/2,top+b['y']+b['h']/2,hwnd)
            p.wait(lambda: p.prop('pause')==before)
            print('PASS',name,'owned popup, menu action, subsequent player click',flush=True)
        click(left+cx,top+cy,hwnd,right=True)
        p.wait(menu)
        click(left+18,top+70,hwnd)
        p.wait(lambda: not menu())
        b=play_button()
        click(left+b['x']+b['w']/2,top+b['y']+b['h']/2,hwnd)
        p.wait(lambda: not p.prop('pause'))
        click(left+cx,top+cy,hwnd,right=True)
        p.wait(menu)
        u.PostMessageW(hwnd,0x10,0,0)
        assert p.proc.wait(timeout=4)==0
        print('PASS click outside, resume playback, normal close with menu visible',flush=True)
finally:
    u.SetCursorPos(previous.x,previous.y)