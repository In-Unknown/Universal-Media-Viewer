"""Console canvas geometry, audio layering/pause and video info policy."""
import time
from player_session import Player, ROOT
from window_capture import window,capture_client
out=ROOT/'portable_config/cache/runtime/console-canvas'
for mode,ext in [('image','png'),('video','mp4'),('audio','wav')]:
 with Player(out/mode,extra_args=[str(ROOT/('portable_config/cache/runtime/flatten-playlist/source.'+ext))]) as p:
  p.wait(lambda:p.prop('user-data/viewer/mode')==mode);time.sleep(.3)
  if mode=='audio':
   before=p.prop('pause');p.cmd('keypress','SPACE');p.wait(lambda:p.prop('pause')!=before)
   p.cmd('keypress','SPACE');p.wait(lambda:p.prop('pause')==before)
  if mode=='audio':
   time.sleep(.3);hwnd=window(p.proc.pid);before_pixels=capture_client(hwnd)
  p.cmd('keypress','/');p.wait(lambda:p.prop('user-data/mpv/console/open'))
  l=p.wait(lambda:p.prop('user-data/viewer/console-layout'))
  d=p.prop('osd-dimensions')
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
   time.sleep(.2);after_pixels=capture_client(hwnd)
   before_pixels.save(out/mode/'before.png');after_pixels.save(out/mode/'after.png')
   x=after_pixels.width-8
   for name,y in [('above',int(l['gradient_top'])-4),('lower',int(l['bottom'])-4),('footer',int(l['bottom'])+15)]:
    old=before_pixels.getpixel((x,y));new=after_pixels.getpixel((x,y))
    if name=='lower':assert sum(new)<sum(old)*.8,(name,old,new)
    else:assert max(abs(old[i]-new[i]) for i in range(3))<=2,(name,old,new)
    print('PIXEL',name,old,new,flush=True)
   before=p.prop('pause');p.cmd('keypress','SPACE');time.sleep(.15);assert p.prop('pause')==before
  log=(out/mode/'player.log').read_text(encoding='utf8',errors='replace')
  assert 'Lua error' not in log and 'stack traceback' not in log
  print('PASS',mode,flush=True)
