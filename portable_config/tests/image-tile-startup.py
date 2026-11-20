"""Real layered TIFF versus exported merged PNG: process-to-visible latency.

PNG currently uses the legacy 16000-axis safety filter, so this compares opening
latency only, NOT equal-resolution zoom quality. No original files are changed.
"""
import argparse,json,time
from pathlib import Path
import numpy as np
from PIL import Image
from player_session import Player
from window_capture import capture,window
from large_image_reference import source_pixels
parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--source',type=Path,required=True)
parser.add_argument('--output',type=Path,required=True)
args=parser.parse_args();out=args.output.resolve();out.mkdir(parents=True,exist_ok=True)
png=out/'merged.png';Image.fromarray(source_pixels(args.source,0,0,790,18901)).save(png)
results=[]
for repeat in range(3):
    for name,source in [('tiff',args.source),('png',png)]:
        start=time.perf_counter()
        with Player(out/f'{name}-{repeat}',isolate_input=True,geometry='800x800+20+20',extra_args=[str(source)]) as p:
            visible=None;full=None;info={}
            while time.perf_counter()-start<15:
                hwnd=window(p.proc.pid);params=p.prop('video-out-params')
                info=p.prop('user-data/viewer/image-stream') or {}
                if hwnd and params:
                    passes=p.prop('vo-passes') or {}
                    compiled=any('Sample resident image pyramid' in v.get('desc','') for a in passes.values() if isinstance(a,list) for v in a)
                    if name=='png' or compiled:
                        frame=np.asarray(capture(hwnd));d=p.prop('osd-dimensions')
                        top=round(d['h']*p.prop('video-margin-ratio-top'))
                        patch=frame[top+32:top+96,32:128,:3]
                        if visible is None and np.mean(abs(patch.astype(float)-32))>3:
                            visible=(time.perf_counter()-start)*1000
                if visible is not None:
                    if name=='png':break
                    # GPU page audit proves original detail, not just a coarse preview.
                    opts=p.prop('glsl-shader-opts');opts[info['shader_prefix']+'/audit_pages']='1'
                    p.cmd('set_property','glsl-shader-opts',opts)
                    frame=np.asarray(capture(hwnd));line=frame[frame.shape[0]//2,:,:3]
                    if np.all((line[:,1]>245)&(line[:,0]<3)):
                        full=(time.perf_counter()-start)*1000;break
                time.sleep(.01)
            if visible is None or (name!='png' and full is None):
                Image.fromarray(frame).save(out/f'{name}-{repeat}-failure.png')
                raise AssertionError((name,repeat,visible,full,info,p.prop('user-data/viewer/image-stream-status')))
            row=dict(kind=name,repeat=repeat,visible_ms=visible,all_pages_ms=full,
                     decode_ms=(p.prop('user-data/viewer/image-stream-status') or {}).get('decode_ms'))
            results.append(row);print(json.dumps(row),flush=True)
(out/'report.json').write_text(json.dumps(results,indent=2),encoding='utf-8')
