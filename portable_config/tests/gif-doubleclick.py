import time,json
from player_session import ROOT,Player
out=ROOT/'portable_config/cache/runtime/gif-doubleclick'
source=ROOT/'portable_config/cache/runtime/gif-image-viewer/animation.png'
with Player(out,isolate_input=True,geometry='800x600+20+20',extra_args=['--pause=no','--input-doubleclick-time=300',str(source)]) as p:
 p.wait(lambda:p.prop('user-data/viewer/mode')=='image',15)
 for paused in [False,True]:
  p.cmd('set_property','pause',paused)
  for full in [True,False]:
   p.cmd('mouse',200,200);time.sleep(.05)
   p.cmd('keydown','MBTN_LEFT');p.cmd('keyup','MBTN_LEFT');time.sleep(.07)
   p.cmd('keypress','MBTN_LEFT_DBL');p.cmd('keyup','MBTN_LEFT')
   p.wait(lambda:p.prop('fullscreen')==full,5)
   time.sleep(.45);assert p.prop('pause')==paused,(paused,full)
 p.cmd('mouse',200,200);p.cmd('keydown','MBTN_LEFT');p.cmd('keyup','MBTN_LEFT')
 p.wait(lambda:p.prop('pause')==False,3)
print(json.dumps(dict(doubleclick_preserves_playing=True,doubleclick_preserves_paused=True,both_fullscreen_directions=True,single_click=True)))
