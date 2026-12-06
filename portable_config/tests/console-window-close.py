"""Info and window controls stay clickable while the console owns text input."""
import time
from player_session import Player, ROOT
out=ROOT/'portable_config/cache/runtime/console-window-close'

def check_info(p, mode):
 d=p.prop('osd-dimensions');scale=p.prop('display-hidpi-scale') or 1
 if mode=='audio':
  def shown():
   layout=p.prop('user-data/viewer/audio-layout') or {}
   return layout.get('target')=='info' and layout.get('progress',0)>.95
  b=p.wait(lambda:next((b for b in (p.prop('user-data/viewer/audio-layout') or {}).get('buttons',[]) if b['name']=='info'),None))
  x,y=b['x']+b['w']/2,b['y']+b['h']/2
 else:
  def shown():
   return bool(p.prop('user-data/viewer/info-visible'))
  if mode=='image':
   x,y=d['w']-24*scale,d['h']-18*scale
  else:
   p.cmd('set_property','pause',False)
   p.cmd('script-message-to','modernz','osc-show')
   b=p.wait(lambda:(p.prop('user-data/viewer/control-bounds') or {}).get('info'))
   x,y=(b['x1']+b['x2'])/2,(b['y1']+b['y2'])/2
 def move():
  p.cmd('mouse',round(x),round(y))
 def click():
  p.cmd('keydown','MBTN_LEFT');p.cmd('keyup','MBTN_LEFT')
 if mode=='video':
  move();p.cmd('script-message-to','modernz','osc-show')
  p.wait(lambda:p.prop('user-data/viewer/osc-visible'))
 p.cmd('set_property','user-data/viewer/debug-console',True)
 p.cmd('keypress','/')
 def draft():
  return (p.prop('user-data/viewer/console-layout') or {}).get('input')
 p.wait(lambda:draft()=='' and p.prop('user-data/mpv/console/command-input'))
 p.cmd('keypress','s');p.wait(lambda:draft()=='s')
 if mode=='video':
  assert p.prop('user-data/viewer/osc-visible'), 'Controls vanished under stationary pointer'
 else:
  move()
 click();p.wait(shown)
 if mode=='video':
  p.wait(lambda:not p.prop('user-data/mpv/console/open'))
  p.cmd('keypress','ESC');p.wait(lambda:not shown())
 else:
  assert draft()=='s'
  p.cmd('keypress','i');p.wait(lambda:draft()=='si')
  assert shown(), 'Typing i toggled the drawer'
  p.cmd('keypress','Ctrl+c');p.wait(lambda:draft()=='')
  time.sleep(.35);click()
  if mode=='audio':
   p.wait(lambda:(p.prop('user-data/viewer/audio-layout') or {}).get('drawer')=='')
  else:
   p.wait(lambda:not shown())
  p.cmd('keypress','ESC');p.wait(lambda:not p.prop('user-data/mpv/console/open'))
 print('PASS',mode,'info click during command entry',flush=True)

for mode,ext in [('image','png'),('video','mp4'),('audio','wav')]:
 with Player(out/mode,geometry='1100x800+20+20',isolate_input=True,extra_args=['--mute=yes',str(ROOT/('portable_config/cache/runtime/flatten-playlist/source.'+ext))]) as p:
  p.wait(lambda:p.prop('user-data/viewer/mode')==mode);time.sleep(.25)
  check_info(p,mode)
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
