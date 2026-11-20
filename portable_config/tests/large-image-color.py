"""Compare large TIFF to ordinary PNG, with independent fixtures and default output.

Includes all 256 gray codes, 16-bit samples and linear Display P3 ICC. Neither
reference generation nor reference rendering invokes the large-image reader.
Requires numpy, Pillow and FFmpeg (iccgen). Output captures are display values,
not a claim of lossless 16/32-bit export through the display's intermediate FBOs.
"""
import argparse
import json
import struct
import subprocess
import time
from pathlib import Path

import numpy as np
from PIL import Image
from player_session import Player, ROOT


def tiff(path, row, height, icc=None):
    """Independent, one-strip RGB8/16 TIFF writer; no viewer encoder involved."""
    width = len(row)
    bits = row.dtype.itemsize * 8
    entries = [(256,4,1,width),(257,4,1,height),(258,3,3,None),
               (259,3,1,1),(262,3,1,2),(273,4,1,None),
               (277,3,1,3),(278,4,1,height),(279,4,1,row.nbytes*height),
               (284,3,1,1)]
    if icc:
        entries.append((34675,7,len(icc),None))
    offset = 8+2+12*len(entries)+4
    bits_offset = offset
    icc_offset = offset+6
    data_offset = icc_offset+len(icc or b'')
    with path.open('wb') as f:
        f.write(b'II'+struct.pack('<HIH',42,8,len(entries)))
        for tag,kind,count,value in entries:
            if value is None:
                value = {258:bits_offset,273:data_offset,34675:icc_offset}[tag]
            f.write(struct.pack('<HHI',tag,kind,count))
            f.write(struct.pack('<H',value)+b'\0\0' if kind==3 and count==1 else struct.pack('<I',value))
        f.write(struct.pack('<IHHH',0,bits,bits,bits))
        f.write(icc or b'')
        for _ in range(height):
            f.write(row.astype('<u2' if bits==16 else 'u1').tobytes())


parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--output',type=Path,required=True)
args=parser.parse_args()
out=args.output.resolve();out.mkdir(parents=True,exist_ok=True)
subprocess.run(['ffmpeg','-v','error','-f','lavfi','-i','color=s=16x16',
    '-vf','format=rgb24,iccgen=color_primaries=smpte432:color_trc=linear',
    '-frames:v','1','-y',str(out/'profile.png')],check=True)
icc=Image.open(out/'profile.png').info['icc_profile']
gray=np.repeat(np.arange(256,dtype=np.uint8)[:,None],3,axis=1)
high=np.repeat(np.linspace(0,65535,512,dtype=np.uint16)[:,None],3,axis=1)
color=np.stack([np.arange(256),255-np.arange(256),np.full(256,95)],axis=1).astype('uint8')
report={}
for name,row,profile in [('gray8',gray,None),('gray16',high,None),('p3-linear',color,icc)]:
    source=out/(name+'.tif');reference=out/(name+'-reference.png')
    tiff(source,row,17001,profile)
    reference_options=[]
    if profile:
        # The fixture declares linear Display P3. Build its reference from the
        # mathematical transfer, independently of the viewer's LittleCMS path.
        # Ordinary PNG carries 16-bit samples; explicit P3 primaries identify
        # their known gamut, with the output transform still at user defaults.
        linear=row.astype(float)/255
        encoded=np.where(linear<=.0031308,linear*12.92,1.055*linear**(1/2.4)-.055)
        reference_row=np.rint(encoded*65535).astype('uint16')
        ppm=out/(name+'.ppm')
        ppm.write_bytes(f'P6\n{len(row)} 64\n65535\n'.encode()+np.repeat(reference_row[None],64,axis=0).astype('>u2').tobytes())
        subprocess.run(['ffmpeg','-v','error','-i',str(ppm),'-frames:v','1','-y',str(reference)],check=True)
        reference_options=['--vf=format=primaries=display-p3:gamma=srgb']
        raw=out/(name+'-linear.rgba')
        subprocess.run([str(ROOT/'portable_config/windows/viewer-image-worker-v4.exe'),
                        '--reference',str(source),'0','0',str(len(row)),'1',str(raw)],check=True)
        decoded=np.fromfile(raw,dtype='<f4').reshape(-1,4)
        # Validate source values including saturated endpoints before display
        # gamut mapping, catching clipping to a narrower working color space.
        assert np.abs(decoded[:,:3]-linear).max()<.0002
    elif row.dtype.itemsize==1:
        Image.fromarray(np.repeat(row[None],64,axis=0)).save(reference,icc_profile=profile)
    else:
        ppm=out/(name+'.ppm')
        ppm.write_bytes(f'P6\n{len(row)} 64\n65535\n'.encode()+np.repeat(row[None],64,axis=0).astype('>u2').tobytes())
        subprocess.run(['ffmpeg','-v','error','-i',str(ppm),'-frames:v','1','-y',str(reference)],check=True)
    with Player(out/name,isolate_input=True, geometry='800x800+6000+0',extra_args=[str(source)]) as p:
        p.wait(lambda:(p.prop('user-data/viewer/image-stream-status') or {}).get('phase')=='viewport',60)
        time.sleep(2.5) # let initial auto-window sizing and loading toast settle
        info=p.prop('user-data/viewer/image-stream');d=p.prop('osd-dimensions')
        if profile:assert info['primaries']=='display-p3'
        top=round(d['h']*p.prop('video-margin-ratio-top'))
        cw=d['w'];ch=d['h']-top-round(d['h']*p.prop('video-margin-ratio-bottom'))
        cx,cy,sx,sy=len(row)/2/cw,17001/2/ch,len(row)/cw,17001/ch
        opts=p.prop('glsl-shader-opts')
        for k,v in dict(center_x=cx,center_y=cy,span_x=sx,span_y=sy).items():opts[info['shader_prefix']+'/'+k]=str(v)
        p.cmd('set_property','glsl-shader-opts',opts)
        request=Path(info['request']);pending=request.with_suffix('.color')
        pending.write_text(f'900 {cx} {cy} {sx} {sy} {cw} {ch}');pending.replace(request)
        p.wait(lambda:(p.prop('user-data/viewer/image-stream-status') or {}).get('id')==900,30)
        time.sleep(.2)
        p.cmd('screenshot-to-file',str(out/(name+'-actual.png')),'window')
        capture=np.asarray(Image.open(out/(name+'-actual.png')))
        actual=capture[top+32,:len(row),:3].astype(int)
        averaged=capture[top+16:top+48,:len(row),0].mean(axis=0)
    with Player(out/(name+'-native'),isolate_input=True, geometry=f'{len(row)}x64+6000+0',extra_args=[
            '--load-scripts=no','--video-unscaled=yes']+reference_options+[str(reference)]) as p:
        p.wait(lambda:p.prop('video-out-params'))
        time.sleep(.2)
        p.cmd('screenshot-to-file',str(out/(name+'-expected.png')),'video')
        expected=np.asarray(Image.open(out/(name+'-expected.png')))[32,:,:3].astype(int)
    error=np.abs(actual-expected)
    report[name]={'max_error':int(error.max()),'mean_error':float(error.mean()),
                  'actual':actual.tolist(),'reference':expected.tolist()}
    assert error.max()<=2 and error.mean()<.5,(name,error.max(),error.mean())
    if name=='gray8':
        assert np.max(np.abs(actual-gray.astype(int)))<=1
        # Native output dithering can duplicate neighboring codes on one row.
        # The spatially averaged ramp must retain every increasing gray step.
        assert np.diff(averaged).min()>.4
    if name=='p3-linear':
        assert np.abs(expected-color.astype(int)).mean()>15,'ICC conversion was not exercised'
        # Also expose the difference to mpv's direct ICC/LUT route instead of
        # silently treating two different gamut-mapping policies as identical.
        direct=out/'p3-direct-icc.png'
        Image.fromarray(np.repeat(row[None],64,axis=0)).save(direct,icc_profile=profile)
        with Player(out/'p3-direct-native',isolate_input=True, geometry=f'{len(row)}x64+6000+0',extra_args=[
                '--load-scripts=no','--video-unscaled=yes',str(direct)]) as p:
            p.wait(lambda:p.prop('video-out-params'));time.sleep(.2)
            p.cmd('screenshot-to-file',str(out/'p3-direct-output.png'),'video')
        direct_pixels=np.asarray(Image.open(out/'p3-direct-output.png'))[32,:,:3].astype(int)
        delta=np.abs(actual-direct_pixels)
        report[name]['direct_icc_route_difference']={'max':int(delta.max()),'mean':float(delta.mean())}
        print('P3 direct native ICC route (different mapping): max',delta.max(),'mean',delta.mean(),flush=True)
    print(name,'default output max',error.max(),'mean',error.mean(),flush=True)
(out/'report.json').write_text(json.dumps(report,indent=2),encoding='utf-8')
print('Independent gray8, gray16 and P3 references passed',flush=True)
