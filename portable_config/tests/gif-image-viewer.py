import time,json
from PIL import Image
from player_session import ROOT,Player
out=ROOT/'portable_config/cache/runtime/gif-image-viewer';out.mkdir(parents=True,exist_ok=True)
f=out/'animation.png'
frames=[Image.new('RGB',(320,200),c) for c in ['red','green','blue','yellow']]
frames[0].save(f,format='GIF',save_all=True,append_images=frames[1:],duration=500,loop=0)
with Player(out/'player',isolate_input=True,extra_args=['--pause=no',str(f)]) as p:
 p.wait(lambda:p.prop('user-data/viewer/mode')=='image',15)
 p.wait(lambda:p.prop('user-data/viewer/animation-controls'),10)
 assert p.prop('file-format')=='gif'
 assert p.prop('loop-file')=='inf'
 t=p.prop('time-pos');time.sleep(.65);assert p.prop('time-pos')!=t
 b=p.prop('user-data/viewer/animation-controls')
 assert b['edge']>0 and b['y']+b['h']==b['edge']
 p.cmd('mouse',160,160);p.cmd('keypress','MBTN_LEFT')
 p.wait(lambda:p.prop('pause')==True,3)
 p.cmd('mouse',int(b['w']*.2),int(b['y']+b['h']/2));time.sleep(.1)
 p.cmd('keydown','MBTN_LEFT');p.cmd('mouse',int(b['w']*.7),int(b['y']+b['h']/2));time.sleep(.15);p.cmd('keyup','MBTN_LEFT');time.sleep(.15)
 assert p.prop('time-pos')>=1, p.prop('time-pos')
 assert p.prop('user-data/viewer/animation-controls')['hover']
 from window_capture import window,capture_client
 capture_client(window(p.proc.pid)).save(out/'hover.png')
 assert p.prop('pause')==True
 p.cmd('set_property','fullscreen',True)
 p.wait(lambda:(p.prop('user-data/viewer/animation-controls') or {}).get('edge')==0,5)
 p.cmd('set_property','fullscreen',False)
 p.cmd('script-message-to','viewer_ui','zoom','1');time.sleep(.4)
 assert any('viewer-image-transform' in x for x in p.prop('glsl-shaders'))
 png=out/'static.gif';frames[0].save(png,format='PNG');p.cmd('loadfile',str(png),'replace')
 p.wait(lambda:p.prop('file-format')=='png_pipe',10);p.wait(lambda:not p.prop('user-data/viewer/animation-controls'),5)
print(json.dumps(dict(gif_bytes_under_png=True,image_mode=True,animated=True,canvas_pause=True,drag_seek=True,hover=True,fullscreen_top=True,image_zoom=True,png_bytes_under_gif=True)))
