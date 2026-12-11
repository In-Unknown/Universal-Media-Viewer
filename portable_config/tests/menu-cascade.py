"""Synthetic full-player pointer tests for cascading menu state."""
import time
from pathlib import Path
from PIL import Image
from player_session import Player, ROOT
out=ROOT/'portable_config/cache/runtime/menu-cascade'
out.mkdir(parents=True,exist_ok=True)
Image.new('RGB',(1600,1000),(60,90,120)).save(out/'sample.png')
with Player(out/'player',geometry='1100x800+20+20',isolate_input=True,extra_args=[str(out/'sample.png')]) as p:
 p.wait(lambda:p.prop('user-data/viewer/mode')=='image')
 def state():return p.prop('user-data/viewer/context-menu-layout') or {}
 def panels():return state().get('panels',[])
 def backdrop_count(count):
  if state().get('backdrop')=='popup':
   return len(panels())==count and float((p.prop('glsl-shader-opts') or {}).get('viewer-menu-glass/enabled',0))==0
  return float((p.prop('glsl-shader-opts') or {}).get('viewer-menu-glass/panel_count',0))==count
 def mouse(x,y):p.cmd('mouse',int(x),int(y));time.sleep(.04)
 def click():p.cmd('keydown','MBTN_LEFT');p.cmd('keyup','MBTN_LEFT');time.sleep(.08)
 def show():
  mouse(100,100);p.cmd('script-message-to','viewer_menu','toggle')
  p.wait(lambda:len(panels())==1);time.sleep(.06)
  l=panels()[0];item=next(e for e in l['items'] if e['text']=='展平文件列表')
  return l['x']+80,item['y']+l['row']/2
 x,y=show();mouse(x,y);time.sleep(.7)
 assert len(panels())==1, 'Hover must not expand a submenu'
 click();assert len(panels())==2
 p.wait(lambda:backdrop_count(2))
 assert panels()[1]['x']>=panels()[0]['x']+panels()[0]['w'], 'Submenu overlaps parent'
 click();assert len(panels())==1
 p.wait(lambda:backdrop_count(1))
 time.sleep(.45);mouse(x+2,y);time.sleep(.4);assert len(panels())==1
 print('PASS hover never opens; click opens and closes',flush=True)
 p.cmd('script-message-to','viewer_menu','close')
 x,y=show();mouse(x,y);click()
 assert len(panels())==2 and panels()[1]['mode']=='click'
 mouse(10,10);time.sleep(.4);assert len(panels())==2
 mouse(x,y);click();assert len(panels())==1
 print('PASS early click pins, outside movement preserves, second click closes',flush=True)
 p.cmd('script-message-to','viewer_menu','close')
 x,y=show();mouse(x,y);click();p.wait(lambda:len(panels())==2)
 child=panels()[1];mouse(child['x']+80,child['items'][0]['y']+child['row']/2)
 time.sleep(.4);assert len(panels())==2
 click();p.wait(lambda:not p.prop('user-data/viewer/context-menu-open'))
 p.wait(lambda:p.prop('user-data/viewer/flatten-folders'))
 print('PASS pointer enters submenu, action executes and closes entire menu',flush=True)
 x,y=show();mouse(x,y);click();p.wait(lambda:len(panels())==2)
 mouse(10,10);time.sleep(.4);assert len(panels())==2
 mouse(x,y);time.sleep(.4);assert len(panels())==2
 print('PASS pointer leave and re-entry preserve expanded submenu',flush=True)
 p.cmd('keypress','ESC');p.wait(lambda:not p.prop('user-data/viewer/context-menu-open'))
 # Keyboard enters the selected submenu and returns without executing it.
 x,y=show();mouse(x,y);p.cmd('keypress','RIGHT')
 p.wait(lambda:len(panels())==2)
 p.cmd('keypress','LEFT');p.wait(lambda:len(panels())==1)
 # Scroll both directions and ensure clipping stays within the panel.
 p.cmd('mouse',int(panels()[0]['x']+40),int(panels()[0]['y']+40))
 for _ in range(25):p.cmd('keypress','DOWN')
 time.sleep(.4)
 l=panels()[0];assert l['offset']>0
 for _ in range(25):p.cmd('keypress','UP')
 time.sleep(.4);assert panels()[0]['offset']<.01
 p.cmd('keypress','ESC')
 print('PASS keyboard submenu navigation and scrolling both directions',flush=True)
 log=(out/'player/player.log').read_text(encoding='utf8',errors='replace')
 assert 'Lua error' not in log and 'stack traceback' not in log
