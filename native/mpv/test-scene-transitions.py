"""Synthetic source handoff and initial fullscreen/maximized regression.

Captures this test's HWND only. A retained old scene is valid; a stretched or
partly replaced scene is not. Polling is measurement, never player behavior.
"""
import ctypes as c, json, sys, time
from ctypes import wintypes as wt
from pathlib import Path
from threading import Event, Thread
import numpy as np
from PIL import Image, ImageDraw
ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/'portable_config/tests'))
sys.path.append(str(ROOT/'portable_config/cache/runtime/capture-tools'))
from player_session import Player
from window_capture import window, u
from windows_capture import WindowsCapture
out=ROOT/'portable_config/cache/native-build/scene-transition-test';out.mkdir(parents=True,exist_ok=True)
exe=ROOT/'portable_config/cache/native-build/core-scene-build-runtime/mpv.exe'
for name,size,color,rect in [('wide.png',(960,640),(30,75,120),(320,160,640,480)),
                           ('long.tif',(790,18901),(30,120,75),(195,10,595,410))]:
    a=Image.new('RGB',size,color);ImageDraw.Draw(a).ellipse(rect,fill=(235,40,40))
    a.save(out/name)
report={'startup':[], 'switches':[]}
u.IsWindowVisible.argtypes=[wt.HWND];u.IsWindowVisible.restype=wt.BOOL
for option in ('--window-maximized=yes','--fullscreen=yes'):
    with Player(out/option[2:].split('=')[0],executable=exe,geometry='800x600+20+20',extra_args=[
            '--viewer-scenes=yes','--gpu-api=d3d11',option,str(out/'wide.png')]) as p:
        hwnd=p.wait(lambda:window(p.proc.pid));sizes=[];stop=Event()
        def observe():
            while not stop.wait(.002):
                if u.IsWindowVisible(hwnd):
                    r=wt.RECT();u.GetClientRect(hwnd,c.byref(r));size=(r.right,r.bottom)
                    if not sizes or sizes[-1]!=size:sizes.append(size)
        watcher=Thread(target=observe);watcher.start()
        try:
            s=p.wait(lambda:(lambda s:s if s['presented'] and s['window-shown'] else None)(p.cmd('viewer-scene-status')))
            time.sleep(.12)
        finally:stop.set();watcher.join()
        assert sizes==[(s['width'],s['height'])],(option,sizes,s)
        report['startup'].append(dict(option=option,visible_sizes=sizes))
        print('PASS single initial visible size',option,sizes,flush=True)
with Player(out/'switches',executable=exe,geometry='1000x760+20+20',extra_args=[
        '--viewer-scenes=yes','--gpu-api=d3d11',str(out/'wide.png')]) as p:
    hwnd=p.wait(lambda:window(p.proc.pid));p.wait(lambda:p.cmd('viewer-scene-status')['window-shown'])
    capture=WindowsCapture(window_hwnd=hwnd,cursor_capture=False)
    samples=[];failures=[];event='initial'
    @capture.event
    def on_frame_arrived(frame,control):
        a=frame.frame_buffer[::2,::2,:3]
        red=(a[:,:,2]>210)&(a[:,:,1]<110)&(a[:,:,0]<110)
        yy,xx=np.where(red);ratio=None
        if len(xx)>120:ratio=(int(xx.max())-int(xx.min())+1)/(int(yy.max())-int(yy.min())+1)
        green=float(((a[:,:,1]>100)&(a[:,:,2]<60)&(a[:,:,0]<100)).mean())
        blue=float(((a[:,:,0]>100)&(a[:,:,1]<100)&(a[:,:,2]<60)).mean())
        row=dict(event=event,ratio=ratio,green=green,blue=blue)
        samples.append(row)
        if ratio is not None and abs(ratio-1)>.05:
            if not failures:Image.fromarray(frame.frame_buffer[:,:,:3][:,:,::-1].copy()).save(out/'failure.png')
            failures.append(row)
    @capture.event
    def on_closed():pass
    control=capture.start_free_threaded()
    try:
        p.wait(lambda:samples)
        for index,name in enumerate(['long.tif','wide.png']*3):
            event=name;before=len(samples);epoch=p.cmd('viewer-scene-status')['content_epoch']
            p.cmd('loadfile',str(out/name))
            p.wait(lambda:p.cmd('viewer-scene-status')['content_epoch']>epoch)
            p.wait(lambda:p.cmd('viewer-scene-status')['presented']>0)
            color='green' if name=='long.tif' else 'blue'
            p.wait(lambda:len(samples)>before and samples[-1][color]>.05,timeout=20)
            assert window(p.proc.pid)==hwnd,'Media change replaced the window'
            time.sleep(.1)
    finally:control.stop();control.wait()
    report['switches']=samples;report['failures']=failures
    (out/'report.json').write_text(json.dumps(report,indent=2),encoding='utf8')
    assert not failures,failures[:3]
    print('PASS source handoff including 790x18901 TIFF:',len(samples),'compositor frames',flush=True)
