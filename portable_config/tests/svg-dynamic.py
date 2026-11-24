"""Real window oracle for lazy vector tiles at allowed magnifications."""
import time,json
from pathlib import Path
import numpy as np
from PIL import Image
from player_session import ROOT,Player
from window_capture import window,capture_client
out=ROOT/'portable_config/cache/runtime/svg-dynamic';out.mkdir(parents=True,exist_ok=True)
source=out/'detail.svg'
# Huge source coordinates normalize to a 1000-CSS-pixel viewport. At initial fit
# the .1px stripe is subpixel; enlarged original raster pixels cannot pass.
source.write_text('<svg xmlns="http://www.w3.org/2000/svg" width="1000" height="1000" viewBox="0 0 1000000000000 1000000000000"><rect width="1000000000000" height="1000000000000" fill="white"/><rect x="500000000000" width="100000000" height="1000000000000" fill="black"/></svg>')
report=[]
with Player(out/'player',isolate_input=True,geometry='800x800+20+20',extra_args=['--target-trc=srgb',str(source)]) as p:
 p.wait(lambda:(p.prop('user-data/viewer/image-stream-status') or {}).get('phase')=='viewport',60)
 info=p.prop('user-data/viewer/image-stream');assert info['vector'] and info['logical_width']==1000
 hwnd=p.wait(lambda:window(p.proc.pid));time.sleep(.2)
 d=p.prop('osd-dimensions');cw=d['w'];top=round(d['h']*p.prop('video-margin-ratio-top'));ch=d['h']-top-round(d['h']*p.prop('video-margin-ratio-bottom'))
 opts=p.prop('glsl-shader-opts');prefix=info['shader_prefix']+'/'
 assert info['width']==524288
 for serial,scale in enumerate([2,16,64,128,131.072,256,512,524.288,8,524.288],100):
  spanx=1000*scale/cw;spany=1000*scale/ch
  opts.update({prefix+k:str(v) for k,v in dict(center_x=.5,center_y=.5,span_x=spanx,span_y=spany).items()})
  p.cmd('set_property','glsl-shader-opts',opts)
  Path(info['request']).write_text(f'{serial} .5 .5 {spanx} {spany} {cw} {ch}')
  start=time.monotonic()
  while True:
   frame=np.asarray(capture_client(hwnd));line=frame[top+ch//2,:,:3];center=cw//2
   # Fine detail must turn solid black at high zoom, with white on both sides.
   if scale<16: ok=(p.prop('user-data/viewer/image-stream-status') or {}).get('id')==serial
   else:
    width=int(.1*scale);ok=np.max(line[center+2:center+max(3,width-2)])<8 if width>=5 else line[center,0]<220
    ok=ok and np.min(line[center-12:center-4])>245 and np.min(line[center+width+4:center+width+12])>245
   if ok:break
   if time.monotonic()-start>15:
    Image.fromarray(frame).save(out/'failed.png');raise AssertionError(('SVG pixels did not resolve',scale,line[center-2:center+18,0].tolist(),p.prop('user-data/viewer/image-stream-status')))
   time.sleep(.03)
  report.append(dict(scale=scale,resolve_ms=round((time.monotonic()-start)*1000)))
 # Exercise the real wheel controller, not only direct shader test poses.
 p.cmd('set_property','user-data/viewer/debug-info',True)
 p.cmd('script-message-to','viewer_ui','zoom','100')
 p.wait(lambda:abs((p.prop('user-data/viewer/image-view') or {}).get('w',0)-524288)<1,10)
 # Native image switch and revisit retain source identity and vector worker.
 png=out/'neighbor.png';Image.new('RGB',(80,40),(12,80,160)).save(png)
 p.cmd('loadfile',str(png),'replace');p.wait(lambda:Path(p.prop('path') or '')==png and p.prop('video-params/w')==80,20)
 p.cmd('loadfile',str(source),'replace');p.wait(lambda:(p.prop('user-data/viewer/image-stream-status') or {}).get('phase')=='viewport',40)
 assert (p.prop('user-data/viewer/image-stream') or {}).get('vector')
(out/'report.json').write_text(json.dumps(report,indent=2))
print(json.dumps(dict(real_window_pixels=True,large_viewbox=True,dynamic_zoom=report,revisit=True)))
