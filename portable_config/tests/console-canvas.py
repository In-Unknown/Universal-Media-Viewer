"""Console canvas geometry, audio layering/pause and video info policy."""
import time
import numpy as np
from player_session import Player, ROOT
from window_capture import window,capture_client
out=ROOT/'portable_config/cache/runtime/console-canvas'
for mode,ext in [('image','png'),('video','mp4'),('audio','wav')]:
 with Player(out/mode,extra_args=[str(ROOT/('portable_config/cache/runtime/flatten-playlist/source.'+ext))]) as p:
  p.wait(lambda:p.prop('user-data/viewer/mode')==mode);time.sleep(.3)
  if mode=='audio':
   before=p.prop('pause');p.cmd('keypress','SPACE');p.wait(lambda:p.prop('pause')!=before)
   p.cmd('keypress','SPACE');p.wait(lambda:p.prop('pause')==before)
  time.sleep(.3);hwnd=window(p.proc.pid);before_pixels=capture_client(hwnd)
  p.cmd('keypress','/');p.wait(lambda:p.prop('user-data/mpv/console/open'))
  l=p.wait(lambda:p.prop('user-data/viewer/console-layout'))
  d=p.prop('osd-dimensions')
  assert l['z']==6000 and l['gradient_top']<l['bottom']
  time.sleep(.2);after_pixels=capture_client(hwnd)
  before_pixels.save(out/mode/'before.png');after_pixels.save(out/mode/'after.png')
  x=after_pixels.width-8
  for name,y in [('above',int(l['gradient_top'])-4),('lower',int(l['bottom'])-4),('footer',int(l['bottom'])+15)]:
   if not 0<=y<after_pixels.height:continue
   old=before_pixels.getpixel((x,y));new=after_pixels.getpixel((x,y))
   if name=='lower':
    # A video may have black letterboxing at the edge. Measure the lit pixels
    # inside the lower gradient instead of requiring black to become darker.
    top=int(l['gradient_top']+(l['bottom']-l['gradient_top'])*.65)
    bottom=int(l['gradient_top']+(l['bottom']-l['gradient_top'])*.9)
    old_region=np.asarray(before_pixels)[top:bottom,after_pixels.width//2:,:3].sum(axis=2)
    new_region=np.asarray(after_pixels)[top:bottom,after_pixels.width//2:,:3].sum(axis=2)
    lit=old_region>60
    assert lit.sum()>100,(mode,'No lit synthetic pixels in gradient')
    ratio=float(np.median(new_region[lit]/old_region[lit]))
    assert ratio<.8,(mode,'lower gradient median ratio',ratio)
    print('GRADIENT',mode,'median ratio',round(ratio,3),'samples',int(lit.sum()),flush=True)
   else:assert max(abs(old[i]-new[i]) for i in range(3))<=2,(mode,name,old,new)
   print('PIXEL',mode,name,old,new,flush=True)
  if mode=='image':
   assert abs(l['bottom']-d['h']*(1-p.prop('video-margin-ratio-bottom')))<1
   assert l['input_y']<l['bottom']<d['h']
   p.cmd('set_property','fullscreen',True)
   p.wait(lambda:abs((p.prop('user-data/viewer/console-layout') or {}).get('bottom',0)-p.prop('osd-dimensions')['h'])<1)
   p.cmd('set_property','fullscreen',False)
   p.wait(lambda:p.prop('user-data/viewer/console-layout')['bottom']<p.prop('osd-dimensions')['h'])
  elif mode=='video':
   p.cmd('script-message-to','viewer_ui','toggle-info')
   p.wait(lambda:p.prop('user-data/viewer/info-visible'))
   p.wait(lambda:not p.prop('user-data/mpv/console/open'))
  else:
   a=p.prop('user-data/viewer/audio-layout')
   assert abs(l['bottom']-a['content_bottom'])<1
   assert l['z']>max(a['layers'].values()) and l['gradient_top']<l['bottom']
   before=p.prop('pause');p.cmd('keypress','SPACE');time.sleep(.15);assert p.prop('pause')==before
  log=(out/mode/'player.log').read_text(encoding='utf8',errors='replace')
  assert 'Lua error' not in log and 'stack traceback' not in log
  print('PASS',mode,flush=True)
