"""Independent source-color / pixel-grid oracle, with default output settings.

Unlike large-image-render.py, references do NOT use the viewer's reader, color
transform or linear-input display path. TIFF RAW samples are read directly;
OpenEXR's Python SDK reads bounded source scanlines. References are ordinary
sRGB PNG images. Requires Pillow, numpy and OpenEXR for EXR input.
"""
import argparse
import json
import math
import struct
import time
from pathlib import Path

import numpy as np
from PIL import Image

from player_session import Player
from window_capture import capture_client as capture, window


from large_image_reference import source_pixels


parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--source', type=Path, required=True)
parser.add_argument('--output', type=Path, required=True)
parser.add_argument('--presented', action='store_true')
parser.add_argument('--gpu-api',choices=('opengl','d3d11'))
args = parser.parse_args()
out = args.output.resolve();out.mkdir(parents=True,exist_ok=True)
source = args.source.resolve()
report = {'source':str(source),'output':'unmodified defaults','regions':[]}
location = '+20+20' if args.presented else '+6000+0'
api=['--gpu-api='+args.gpu_api] if args.gpu_api else []
with Player(out/'viewer',isolate_input=True, geometry='800x800'+location,extra_args=api+[str(source)]) as p:
    p.wait(lambda:(p.prop('user-data/viewer/image-stream-status') or {}).get('phase')=='viewport',90)
    info=p.prop('user-data/viewer/image-stream');w,h=info['width'],info['height']
    assert info['protocol']==5
    assert p.prop('video-out-params')['pixelformat']=='gbrapf32'
    assert p.prop('video-out-params')['gamma']=='srgb'
    p.cmd('set_property','user-data/viewer/debug-info',True)
    # Use real UI actions, rather than bypassing the zoom controller for this check.
    p.cmd('script-message-to','viewer_ui','actual-size')
    p.wait(lambda: abs((p.prop('user-data/viewer/image-view') or {}).get('w',0)-w)<.01)
    p.cmd('script-message-to','viewer_ui','zoom-center','20')
    time.sleep(.5)
    zoom=p.prop('user-data/viewer/image-view')
    assert zoom['w']/w >= 16-.01, zoom
    report['maximum_pixel_magnification']=zoom['w']/w
    p.cmd('script-message-to','viewer_ui','actual-size')
    time.sleep(2.5)
    d=p.prop('osd-dimensions')
    top=round(d['h']*p.prop('video-margin-ratio-top'))
    cw=d['w'];ch=d['h']-top-round(d['h']*p.prop('video-margin-ratio-bottom'))
    for index,(fraction,scale) in enumerate(((0,1),(.5,1),(1,1),(.5,4))):
        ox=max(0,math.floor((w-cw/scale)*fraction))
        oy=max(0,math.floor((h-ch/scale)*fraction))
        cx,cy=(w/2-ox)*scale/cw,(h/2-oy)*scale/ch
        sx,sy=w*scale/cw,h*scale/ch
        opts=p.prop('glsl-shader-opts')
        for k,v in dict(center_x=cx,center_y=cy,span_x=sx,span_y=sy).items():opts[info['shader_prefix']+'/'+k]=str(v)
        p.cmd('set_property','glsl-shader-opts',opts)
        request=Path(info['request']);pending=request.with_suffix('.oracle')
        serial=9000+index
        pending.write_text(f'{serial} {cx:.15g} {cy:.15g} {sx:.15g} {sy:.15g} {cw} {ch}')
        pending.replace(request)
        state=p.wait(lambda:(p.prop('user-data/viewer/image-stream-status') or {}).get('id')==serial and p.prop('user-data/viewer/image-stream-status'),45)
        assert state['source_step']==1,state
        time.sleep(.15)
        p.cmd('screenshot-to-file',str(out/f'viewer-{index}.png'),'window')
        if args.presented:capture(window(p.proc.pid)).save(out/f'presented-{index}.png')
        rw,rh=min(192//scale,w-ox-16),min(128//scale,h-oy-16)
        data=source_pixels(source,ox+16,oy+16,rw,rh)
        data=np.repeat(np.repeat(data,scale,axis=0),scale,axis=1)
        # Keep the reference patch away from DWM's rounded client corners.
        Image.fromarray(np.pad(data,((16,16),(16,16),(0,0)),mode='edge')).save(out/f'reference-{index}.png')
        report['regions'].append(dict(x=ox+16,y=oy+16,w=rw*scale,h=rh*scale,scale=scale))
    report['metadata']=p.prop('user-data/viewer/metadata')
for i,region in enumerate(report['regions']):
    rw,rh,scale=region['w'],region['h'],region['scale']
    with Player(out/f'native-{i}',isolate_input=True, geometry=f'{rw+32}x{rh+32}'+location,extra_args=api+[
            '--load-scripts=no','--video-unscaled=yes',str(out/f'reference-{i}.png')]) as ref:
        ref.wait(lambda:ref.prop('video-out-params'))
        time.sleep(.2)
        ref.cmd('screenshot-to-file',str(out/f'native-{i}.png'),'video')
        with Image.open(out/f'native-{i}.png') as padded:
            reference=padded.crop((16,16,16+rw,16+rh))
        reference.save(out/f'native-{i}.png')
        if args.presented:
            native=capture(window(ref.proc.pid));x=(native.width-rw)//2;y=(native.height-rh)//2
            native.crop((x,y,x+rw,y+rh)).save(out/f'native-presented-{i}.png')
    for prefix in (['viewer','presented'] if args.presented else ['viewer']):
        actual=np.asarray(Image.open(out/f'{prefix}-{i}.png'))[top+16*scale:top+16*scale+rh,16*scale:16*scale+rw,:3]
        expected=np.asarray(Image.open(out/(f'native-{i}.png' if prefix=='viewer' else f'native-presented-{i}.png')))[:,:,:3]
        error=np.abs(actual.astype(float)-expected)
        region[prefix+'_max_error']=float(error.max());region[prefix+'_mean_error']=float(error.mean())
        print(i,scale,prefix,'max',error.max(),'mean',error.mean(),flush=True)
        assert np.quantile(error,.99)<=2 and error.mean()<.65,region
(out/'report.json').write_text(json.dumps(report,ensure_ascii=False,indent=2),encoding='utf-8')
print('Independent original source, default output, 100% and 400% passed',flush=True)
