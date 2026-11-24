"""Presented-pixel sampling across window state transitions, synthetic media only.
Sampling is not an exhaustive capture of all DWM scanouts.
"""
import ctypes as c,json,time,sys,os
import numpy as np
from player_session import Player,ROOT
from window_capture import window,capture_client
u=c.WinDLL('user32');u.ShowWindowAsync.argtypes=[c.c_void_p,c.c_int];u.IsIconic.argtypes=[c.c_void_p]
out=ROOT/'portable_config/cache/runtime/window-scene-transitions';out.mkdir(parents=True,exist_ok=True)
report=[]
for mode,ext in [('image','png'),('video','mp4'),('audio','wav')]:
 if len(sys.argv)>1 and mode!=sys.argv[1]:continue
 with Player(out/mode,extra_args=[str(ROOT/('portable_config/cache/runtime/flatten-playlist/source.'+ext))]+os.environ.get('VIEWER_TEST_VO_ARGS','').split()) as p:
  p.wait(lambda:p.prop('user-data/viewer/mode')==mode);hwnd=window(p.proc.pid);time.sleep(.3)
  samples=[]
  def sample(tag):
   if u.IsIconic(hwnd):return
   im=capture_client(hwnd);a=np.asarray(im);h,w=a.shape[:2]
   white=np.all(a>180,axis=2).mean()
   # A giant rescaled title/icon consumes much more than normal chrome or record ink.
   assert white<.15,(mode,tag,'giant UI',white)
   if mode=='audio':
    mask=(a[:,:,0]>210)&(a[:,:,1]<110)&(a[:,:,2]<110)
    yy,xx=np.where(mask)
    if len(xx)>100:
     ratio=(int(xx.max())-int(xx.min())+1)/(int(yy.max())-int(yy.min())+1)
     if abs(ratio-1)>.045:im.save(out/mode/'failure.png')
     assert abs(ratio-1)<.045,(mode,tag,'distorted disc',ratio)
    if white<=.0003:im.save(out/mode/'failure.png');print('FAIL-SIZE',w,h,p.prop('osd-dimensions'),flush=True)
    assert white>.0003,(mode,tag,'missing audio scene',white)
   samples.append({'event':tag,'w':w,'h':h,'white_fraction':round(float(white),6)})
   if len(samples)==1:im.save(out/mode/'initial.png')
  sample('initial')
  for n in range(4):
   u.ShowWindowAsync(hwnd,6);time.sleep(.08)
   u.ShowWindowAsync(hwnd,9)
   for _ in range(3):sample('restore');time.sleep(.015)
   p.cmd('set_property','window-maximized',True)
   for _ in range(3):sample('maximize');time.sleep(.015)
   p.cmd('set_property','window-maximized',False)
   for _ in range(3):sample('unmaximize');time.sleep(.015)
   p.cmd('set_property','fullscreen',True);sample('fullscreen')
   p.cmd('set_property','fullscreen',False);sample('leave-fullscreen')
  log=(out/mode/'player.log').read_text(encoding='utf8',errors='replace')
  assert 'Lua error' not in log and 'stack traceback' not in log
  report.append({'mode':mode,'samples':samples})
  print('PASS',mode,len(samples),'presented frames',flush=True)
(out/'report.json').write_text(json.dumps(report,indent=2),encoding='utf8')
