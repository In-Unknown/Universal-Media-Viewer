"""Window close remains clickable while command console owns keyboard input."""
import time
from player_session import Player, ROOT
out=ROOT/'portable_config/cache/runtime/console-window-close'
for mode,ext in [('image','png'),('video','mp4'),('audio','wav')]:
 with Player(out/mode,extra_args=[str(ROOT/('portable_config/cache/runtime/flatten-playlist/source.'+ext))]) as p:
  p.wait(lambda:p.prop('user-data/viewer/mode')==mode);time.sleep(.25)
  p.cmd('keypress','/');p.wait(lambda:p.prop('user-data/mpv/console/open'))
  d=p.prop('osd-dimensions');s=p.prop('display-hidpi-scale') or 1
  if mode=='audio':
   l=p.prop('user-data/viewer/audio-layout')
   b=next(b for b in l['buttons'] if b['name']=='close');x=b['x']+b['w']/2;y=b['y']+b['h']/2
  else:x=d['w']-24*s;y=24*s
  p.cmd('mouse',int(x),int(y));time.sleep(.15)
  assert p.prop('user-data/mpv/console/open'), 'Console unexpectedly dismissed'
  # Dragging off the button cancels close and keeps the console open.
  p.cmd('keydown','MBTN_LEFT');p.cmd('mouse',int(d['w']/2),int(d['h']/2));time.sleep(.06)
  p.cmd('keyup','MBTN_LEFT');time.sleep(.08)
  assert p.prop('user-data/mpv/console/open') and p.proc.poll() is None
  time.sleep(.6)
  p.cmd('mouse',int(x),int(y));time.sleep(.1)
  p.cmd('keydown','MBTN_LEFT');p.cmd('keyup','MBTN_LEFT')
  p.wait(lambda:p.proc.poll() is not None,4)
  print('PASS',mode,'console stays open, drag-off cancels, close click exits',flush=True)
