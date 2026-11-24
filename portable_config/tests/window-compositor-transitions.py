"""Capture only our synthetic HWND using Windows Graphics Capture.

Install windows-capture==2.0.1 into cache/runtime/capture-tools. Unlike screen
cropping during a DWM animation, this never includes other applications.
PrintWindow is not an authoritative oracle for DirectComposition surfaces.
"""
import ctypes as c
import json, os, sys, time
from threading import Lock
from player_session import Player, ROOT
from window_capture import window, u
sys.path.append(str(ROOT/'portable_config/cache/runtime/capture-tools'))
from windows_capture import WindowsCapture
import numpy as np
from PIL import Image

out=ROOT/'portable_config/cache/runtime/window-compositor-transitions'
if '--minimize-only' in sys.argv: out=out/'minimize-only'
report=[]
for mode, ext in [('image','png'),('video','mp4'),('audio','wav')]:
 if len(sys.argv)>1 and mode!=sys.argv[1]: continue
 with Player(out/mode,geometry='1100x800+20+20',extra_args=[str(ROOT/('portable_config/cache/runtime/flatten-playlist/source.'+ext))]+os.environ.get('VIEWER_TEST_VO_ARGS','').split()) as p:
  p.wait(lambda:p.prop('user-data/viewer/mode')==mode)
  hwnd=p.wait(lambda:window(p.proc.pid));time.sleep(.4)
  capture=WindowsCapture(window_hwnd=hwnd,cursor_capture=False)
  lock=Lock(); samples=[]; failures=[]; event='initial'
  @capture.event
  def on_frame_arrived(frame,control):
   a=frame.frame_buffer[::2,::2,:3]
   white=float(np.all(a>180,axis=2).mean())
   ratio=None
   if mode=='audio':
    red=(a[:,:,2]>210)&(a[:,:,1]<110)&(a[:,:,0]<110)
    yy,xx=np.where(red)
    if len(xx)>100: ratio=(int(xx.max())-int(xx.min())+1)/(int(yy.max())-int(yy.min())+1)
   bad=white>.15 or (mode=='audio' and (white<.0003 or (ratio is not None and abs(ratio-1)>.045)))
   row=dict(event=event,width=frame.width,height=frame.height,white=white,disc_ratio=ratio)
   with lock:
    samples.append(row)
    if bad:
     if not failures:Image.fromarray(frame.frame_buffer[:,:,:3][:,:,::-1].copy()).save(out/mode/'failure.png')
     failures.append(row)
  @capture.event
  def on_closed(): pass
  control=capture.start_free_threaded()
  try:
   p.wait(lambda:len(samples)>0)
   for n in range(4):
    event='minimize';u.ShowWindowAsync(hwnd,6);time.sleep(.12)
    event='restore';u.ShowWindowAsync(hwnd,9);time.sleep(.24)
    transitions=[] if '--minimize-only' in sys.argv else [('window-maximized',True,'maximize'),('window-maximized',False,'unmaximize'),('fullscreen',True,'fullscreen'),('fullscreen',False,'leave-fullscreen')]
    for prop,value,tag in transitions:
     event=tag;p.cmd('set_property',prop,value);time.sleep(.24)
   time.sleep(.2)
  finally:control.stop();control.wait()
  row=dict(mode=mode,samples=samples,failures=failures)
  report.append(row);(out/'report.json').write_text(json.dumps(report,indent=2),encoding='utf8')
  assert not failures,(mode,failures[:3])
  print('PASS',mode,len(samples),'WGC compositor frames',flush=True)
