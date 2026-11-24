"""Every presented frame of reverse vector zoom must retain a smooth edge."""
import json,time
from pathlib import Path
import numpy as np
from player_session import ROOT,Player
from window_capture import window,capture_client
out=ROOT/'portable_config/cache/runtime/svg-continuous';out.mkdir(parents=True,exist_ok=True)
source=out/'edge.svg'
source.write_text('<svg xmlns="http://www.w3.org/2000/svg" width="1000" height="1000"><rect width="1000" height="1000" fill="white"/><rect x="499" y="0" width="2" height="1000" fill="black"/></svg>')
report=[]
with Player(out/'player',geometry='2400x1600+20+20',isolate_input=True,extra_args=['--target-trc=srgb',str(source)]) as p:
 p.wait(lambda:(p.prop('user-data/viewer/image-stream-status') or {}).get('phase')=='viewport',60)
 info=p.prop('user-data/viewer/image-stream');hwnd=p.wait(lambda:window(p.proc.pid))
 d=p.prop('osd-dimensions');cw=d['w'];top=round(d['h']*p.prop('video-margin-ratio-top'));ch=d['h']-top-round(d['h']*p.prop('video-margin-ratio-bottom'))
 opts=p.prop('glsl-shader-opts');prefix=info['shader_prefix']+'/'
 def pose(scale,serial):
  sx,sy=1000*scale/cw,1000*scale/ch
  opts.update({prefix+k:str(v) for k,v in dict(center_x=.5,center_y=.5,span_x=sx,span_y=sy).items()})
  p.cmd('set_property','glsl-shader-opts',opts)
  request=Path(info['request']);tmp=request.with_suffix('.next');tmp.write_text(f'{serial} .5 .5 {sx} {sy} {cw} {ch}')
  for retry in range(100):
   try:tmp.replace(request);break
   except PermissionError:
    if retry==99:raise
    time.sleep(.002)
 pose(100,1000);p.wait(lambda:(p.prop('user-data/viewer/image-stream-status') or {}).get('id')==1000,30);time.sleep(.5)
 scales=[100*2**(-i/24) for i in range(100)]
 scales+=list(reversed(scales))
 scales+=[min(524.288,100*2**(i/24)) for i in range(1,59)]
 for i,scale in enumerate(scales):
  pose(scale,1001+i)
  frame=np.asarray(capture_client(hwnd));ys=np.arange(ch//4,3*ch//4)
  band=frame[top+ys,cw//4:3*cw//4,0].astype(float)
  # Fit a diagonal threshold crossing; coarse fallback creates staircase errors.
  edges=np.argmax(band<128,axis=1).astype(float)+cw//4
  slope,offset=np.polyfit(ys,edges,1);error=np.percentile(np.abs(edges-(slope*ys+offset)),95)
  soft=np.percentile(np.sum((band>24)&(band<231),axis=1),95)
  report.append(dict(scale=scale,edge_error=float(error),soft_width=float(soft)))
  if error>1.5 or soft>5:
   from PIL import Image
   Image.fromarray(frame).save(out/'failed.png')
   (out/'report.json').write_text(json.dumps(report))
   raise AssertionError(dict(frame=i,scale=scale,edge_error=error,soft_width=soft,canvas=[cw,ch],status=p.prop('user-data/viewer/image-stream-status')))
 (out/'report.json').write_text(json.dumps(report))
 print(json.dumps(dict(frames=len(report),canvas=[cw,ch],max_edge_error=max(x['edge_error'] for x in report),max_soft_width=max(x['soft_width'] for x in report))))
