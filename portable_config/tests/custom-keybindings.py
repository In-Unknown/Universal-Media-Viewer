"""Only viewer shortcuts and explicitly allowed native replacements remain."""
import time
from player_session import Player, ROOT
out=ROOT/'portable_config/cache/runtime/custom-keybindings'
for mode,ext in [('image','png'),('video','mp4'),('audio','wav')]:
 source=ROOT/('portable_config/cache/runtime/flatten-playlist/source.'+ext)
 with Player(out/mode,extra_args=[str(source)]) as p:
  p.wait(lambda:p.prop('user-data/viewer/mode')==mode);time.sleep(.25)
  assert p.prop('options/input-builtin-bindings') is False
  rows=p.prop('input-bindings');active=[r for r in rows if r.get('priority',-1)>=0]
  assert not [r for r in active if r['section']=='default' and r['is_weak']]
  keys={r['key'] for r in active}
  assert {'/','Ctrl+w','ESC','F11','i','s','Ctrl+c'}<=keys
  assert not ({'q','Q','`','1' if mode!='image' else '2','3','A','Alt+s','Ctrl+r','Ctrl+v','Ctrl+h','Ctrl+p'} & keys)
  before=(p.prop('path'),p.prop('pause'),p.prop('speed'),p.prop('brightness'))
  for key in ['q','Q','`','3','[','p']:p.cmd('keypress',key)
  time.sleep(.15)
  assert before==(p.prop('path'),p.prop('pause'),p.prop('speed'),p.prop('brightness'))
  p.cmd('keypress','/')
  p.wait(lambda:p.prop('user-data/mpv/console/open'))
  p.cmd('keypress','ESC');p.wait(lambda:not p.prop('user-data/mpv/console/open'))
  p.cmd('keypress','MENU');p.wait(lambda:p.prop('user-data/viewer/context-menu-open'))
  p.cmd('keypress','ESC');p.wait(lambda:not p.prop('user-data/viewer/context-menu-open'))
  p.cmd('keypress','ESC' if mode=='image' else 'Ctrl+w')
  p.wait(lambda:p.proc.poll() is not None)
  print('PASS',mode,'native keys disabled, custom menu retained, slash console, exit',flush=True)
