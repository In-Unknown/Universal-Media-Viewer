"""Measure cold/hot 64K source regions against independent original samples.

Capture presented windows only; record real refinement latency, including
request publication and transport, rather than treating worker completion as
proof that the screen is sharp. Does not claim physical scan-out measurement.
"""
import argparse,json,time
from pathlib import Path
import numpy as np
from player_session import Player
from window_capture import capture_client as capture,window,u
from large_image_reference import source_pixels

parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--source',type=Path,required=True)
parser.add_argument('--output',type=Path,required=True)
parser.add_argument('--transitions',action='store_true')
args=parser.parse_args();out=args.output.resolve();out.mkdir(parents=True,exist_ok=True)
points=[(16000,8000),(32000,16000),(48000,24000),(24000,16000),(40000,16000),(32000,8000)]
refs=[source_pixels(args.source,x,y,128,96) for x,y in points]
strip=source_pixels(args.source,32000,16000,64*20+128,96)
report={'samples':[]};start=time.perf_counter()
with Player(out/'player',isolate_input=True,geometry='1100x800+20+20',extra_args=[
        '--target-trc=srgb',str(args.source)]) as p:
    p.wait(lambda:(p.prop('user-data/viewer/image-stream-status') or {}).get('phase')=='viewport',90)
    info=p.prop('user-data/viewer/image-stream');report['info']=info
    report['initial_status']=p.prop('user-data/viewer/image-stream-status')
    report['first_worker_viewport_ms']=(time.perf_counter()-start)*1000
    hwnd=p.wait(lambda:window(p.proc.pid));time.sleep(.3)
    d=p.prop('osd-dimensions');cw=d['w'];top=round(d['h']*p.prop('video-margin-ratio-top'))
    ch=d['h']-top-round(d['h']*p.prop('video-margin-ratio-bottom'));w,h=info['width'],info['height']
    opts=p.prop('glsl-shader-opts');prefix=info['shader_prefix']+'/'
    request=Path(info['request']);pending=request.with_suffix('.test')
    # Two tours: first touches new level-0 pages, second should hit the cache.
    for i in range(38):
        if args.transitions and i in (6,12,18,24,30,34):
            if i==6:u.SetWindowPos(hwnd,None,20,20,900,550,0x0014)
            elif i==12:p.cmd('set_property','window-maximized',True)
            elif i==18:p.cmd('set_property','window-maximized',False)
            elif i==24:p.cmd('set_property','fullscreen',True)
            elif i==30:p.cmd('set_property','fullscreen',False)
            elif i==34:u.SetWindowPos(hwnd,None,20,20,1100,800,0x0014)
            time.sleep(.2)
            d=p.prop('osd-dimensions');cw=d['w'];top=round(d['h']*p.prop('video-margin-ratio-top'))
            ch=d['h']-top-round(d['h']*p.prop('video-margin-ratio-bottom'))
            opts=p.prop('glsl-shader-opts')
        j=i%6;x,y=points[j];scale=128 if 12<=i<18 else 1
        if i>=18:x,y=32000+(i-18)*64,16000
        ox=x-16/scale;oy=y-16/scale
        cx,cy,sx,sy=(w/2-ox)*scale/cw,(h/2-oy)*scale/ch,w*scale/cw,h*scale/ch
        opts.update({prefix+k:str(v) for k,v in dict(center_x=cx,center_y=cy,span_x=sx,span_y=sy).items()})
        before=p.prop('user-data/viewer/image-stream-status')['upload_bytes'];begin=time.perf_counter()
        p.cmd('set_property','glsl-shader-opts',opts)
        pending.write_text(f'{9000+i} {cx:.15g} {cy:.15g} {sx:.15g} {sy:.15g} {cw} {ch}');pending.replace(request)
        expected=refs[j].astype(int) if scale==1 else np.broadcast_to(refs[j][0,0],(96,128,3)).astype(int)
        if i>=18:expected=strip[:,(i-18)*64:(i-18)*64+128].astype(int)
        while True:
            frame=np.asarray(capture(hwnd));actual=frame[top+16:top+112,16:144,:3].astype(int)
            error=np.abs(actual-expected)
            if np.quantile(error,.99)<=2 and error.mean()<.5:break
            assert time.perf_counter()-begin<3,(i,float(error.mean()),'view did not reach original detail')
        elapsed=(time.perf_counter()-begin)*1000
        state=p.wait(lambda:(p.prop('user-data/viewer/image-stream-status') or {}).get('id')==9000+i and p.prop('user-data/viewer/image-stream-status'),5)
        sample=dict(index=i,scale=scale,x=x,y=y,ms=elapsed,max_error=int(error.max()),mean_error=float(error.mean()),upload_bytes=state['upload_bytes']-before)
        report['samples'].append(sample);print(json.dumps(sample),flush=True)
    report['worker_peak_mib']=state['worker_peak_mib']
(out/'report.json').write_text(json.dumps(report,indent=2),encoding='utf-8')
