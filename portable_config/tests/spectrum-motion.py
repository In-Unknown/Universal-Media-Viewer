"""Deterministic zoom-history and translated-frame regression, using real rendering."""
import json, subprocess
import numpy as np
from PIL import Image
from player_session import ROOT

out=ROOT/'portable_config/cache/spectrum-motion'
out.mkdir(parents=True,exist_ok=True)
r=subprocess.run([str(ROOT/'build/runtime/mpv.exe'),'--no-config','--pause','--vo=null','--ao=null',
    '--script='+str(ROOT/'portable_config/tests/spectrum-motion.lua'),
    str(ROOT/'portable_config/cache/spectrum-resolution/detail.wav')],capture_output=True,text=True,encoding='utf-8',errors='replace',timeout=25)
(out/'motion.log').write_text(r.stdout+r.stderr,encoding='utf-8')
assert r.returncode==0,r.stdout+r.stderr
report=[]
for span in [15,7,1]:
    def frames(name):
        return [np.fromfile(out/f'{name}-{span}-{i}.bgra',dtype=np.uint8).reshape(316,832,4)[:,:,:3].astype(float) for i in range(8)]
    a,b=frames('initial'),frames('roundtrip')
    differences=[float(np.abs(x-y).mean()) for x,y in zip(a,b)]
    # Stay inside decoded data, excluding fixed labels, cursor and hatch.
    roi=np.r_[320:400,430:510]
    shift=float(np.abs(b[4][:,roi]-b[0][:,roi+1]).mean())
    assert max(differences)==0,(span,differences)
    assert shift<1,(span,shift)
    fractional=[float(np.abs(b[i][:,roi]-((1-i/4)*b[0][:,roi]+i/4*b[4][:,roi])).max()) for i in [1,2,3]]
    assert max(fractional)<=1,(span,fractional)
    report.append({'span':span,'history_difference':differences,'one_pixel_translation_error':shift,'subpixel_maximum_errors':fractional})
    for name in ['initial','roundtrip']:
        Image.frombytes('RGBA',(832,316),(out/f'{name}-{span}-0.bgra').read_bytes(),'raw','BGRA').save(out/f'{name}-{span}.png')
    images=[Image.frombytes('RGBA',(832,316),(out/f'roundtrip-{span}-{i}.bgra').read_bytes(),'raw','BGRA').convert('RGB') for i in range(8)]
    images[0].save(out/f'motion-{span}.gif',save_all=True,append_images=images[1:],duration=100,loop=0)
(out/'report.json').write_text(json.dumps(report,indent=2),encoding='utf-8')
print(json.dumps(report,indent=2))
