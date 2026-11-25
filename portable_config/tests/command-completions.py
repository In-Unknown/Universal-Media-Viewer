"""Structured completion metadata never enters the command input."""
import time
from player_session import Player,ROOT
from window_capture import window,capture_client
out=ROOT/'portable_config/cache/runtime/command-completions'
with Player(out,extra_args=[str(ROOT/'portable_config/cache/runtime/flatten-playlist/source.png')]) as p:
 p.wait(lambda:p.prop('user-data/viewer/mode')=='image')
 p.cmd('script-message-to','commands','type','see','4','yes')
 data=p.wait(lambda:(p.prop('user-data/viewer/command-completions') or {}).get('rows'))
 assert data[0]['name']=='seek' and data[0]['description']=='跳转播放位置'
 assert '<target:Time>' in data[0]['signature'] and '[legacy:Choice]' in data[0]['signature']
 time.sleep(.2);capture_client(window(p.proc.pid)).save(out/'rows.png')
 p.cmd('keypress','TAB');p.cmd('keypress','ESC')
 p.cmd('script-message-to','commands','type','set pause no','13','yes')
 time.sleep(.15);p.cmd('keypress','ENTER');p.wait(lambda:p.prop('pause') is False)
 p.cmd('script-message-to','commands','type','s','2','yes')
 p.wait(lambda:(p.prop('user-data/viewer/command-completions') or {}).get('total',0)>8)
 p.cmd('set_property','user-data/viewer/debug-console',True)
 layout=p.prop('user-data/viewer/console-layout')
 p.cmd('mouse',80,round((layout['completion_top']+layout['completion_bottom'])/2))
 p.cmd('keypress','WHEEL_DOWN')
 p.wait(lambda:(p.prop('user-data/viewer/command-completions') or {}).get('first',0)>1)
 assert p.prop('user-data/viewer/console-layout')['input']=='s'
 p.cmd('keypress','WHEEL_UP')
 p.wait(lambda:(p.prop('user-data/viewer/command-completions') or {}).get('first')==1)
 assert p.prop('user-data/viewer/console-layout')['input']=='s'
 for _ in range(12):p.cmd('keypress','TAB')
 p.wait(lambda:(p.prop('user-data/viewer/command-completions') or {}).get('first',0)>1)
 for _ in range(11):p.cmd('keypress','Shift+TAB')
 p.wait(lambda:(p.prop('user-data/viewer/command-completions') or {}).get('first')==1)
 print('PASS command/Chinese description/native schema; wheel scroll without history/input changes; forward/reverse overflow; unchanged execution')
