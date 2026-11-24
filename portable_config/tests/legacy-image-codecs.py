"""Synthetic decoder/service checks. No source names or logs leave this test."""
from pathlib import Path
import ctypes as C
import io
import json
import os
import shutil
import struct
import subprocess
import time
import urllib.request
from PIL import Image, ImageCms
from player_session import ROOT, Player

out=ROOT/'portable_config/cache/runtime/legacy-codecs-test';out.mkdir(parents=True,exist_ok=True)
codec=ROOT/'portable_config/windows/image-codecs/viewer-image-codecs.exe'
magick=Path('C:/msys64/mingw64/bin/magick.exe')
assert magick.exists(), 'Fixture generator required'
png=out/'source.png'
pixels=Image.new('RGB',(32,24),(40,120,200));pixels.save(png)
samples=[]
for fmt,ext in [('JNG','jng'),('MNG','mng'),('WBMP','wap'),('PICT','pct')]:
    path=out/('sample.'+ext)
    r=subprocess.run([str(magick),str(png),fmt+':'+str(path)],capture_output=True)
    assert r.returncode==0,'fixture generation failed'
    samples.append((fmt,path))
(out/'sample.koa').write_bytes(b'\x00\x60'+bytes(8000)+bytes(1000)+bytes(1000)+b'\x06')
samples.append(('KOALA',out/'sample.koa'))
row=bytes([0x90,128,0]);(out/'sample.cut').write_bytes(struct.pack('<HHH',16,12,0)+(struct.pack('<H',len(row))+row)*12)
samples.append(('CUT',out/'sample.cut'))
# CxImage SKA: packed little-endian header, RGB palette, top-down indices.
palette=bytes(v for i in range(256) for v in (i,255-i,(i*3)%256))
ska_indices=bytes((x+y*7)%256 for y in range(19) for x in range(23))
(out/'sample.ska').write_bytes(struct.pack('<HHBI',23,19,3,0x01000000)+palette+ska_indices)
samples.append(('SKA',out/'sample.ska'))
# Query runtime plugin IDs (the packaged FreeImage omits the G3 slot).
dll_scope=os.add_dll_directory(str(codec.parent))
fi=C.CDLL(str(codec.parent/'libfreeimage-3.dll'));fi.FreeImage_Initialise(0)
fi.FreeImage_GetFIFFromFormat.argtypes=[C.c_char_p]
fi.FreeImage_LoadU.argtypes=[C.c_int,C.c_wchar_p,C.c_int];fi.FreeImage_LoadU.restype=C.c_void_p
fi.FreeImage_SaveU.argtypes=[C.c_int,C.c_void_p,C.c_wchar_p,C.c_int];fi.FreeImage_Unload.argtypes=[C.c_void_p]
bitmap=fi.FreeImage_LoadU(fi.FreeImage_GetFIFFromFormat(b'PNG'),str(png),0)
assert fi.FreeImage_SaveU(fi.FreeImage_GetFIFFromFormat(b'JPEG-XR'),bitmap,str(out/'sample.wdp'),100)
fi.FreeImage_Unload(bitmap);samples.append(('JPEG-XR',out/'sample.wdp'))
decoded={}
for fmt,path in samples:
    target=out/(fmt+'.tif')
    r=subprocess.run([str(codec),'--decode',str(path),str(target)],capture_output=True,timeout=30)
    assert r.returncode==0,'decoder failed'
    info=json.loads(r.stdout);assert info['format']==fmt
    with Image.open(target) as im: decoded[fmt]=(im.size,im.convert('RGBA').tobytes())
    if fmt in ['MNG','PICT','JPEG-XR']:assert decoded[fmt][1]==pixels.convert('RGBA').tobytes()
    if fmt=='KOALA':assert decoded[fmt][0]==(320,200)
    if fmt=='CUT':assert decoded[fmt][0]==(16,12)
    if fmt=='SKA':
        expected=Image.frombytes('P',(23,19),ska_indices);expected.putpalette(palette)
        assert decoded[fmt]==(expected.size,expected.convert('RGBA').tobytes())

# A renamed PNG retains actual content and ICC, not the hinted legacy decoder.
profile=ImageCms.ImageCmsProfile(ImageCms.createProfile('sRGB')).tobytes()
renamed=out/'renamed.cut';pixels.save(renamed,format='PNG',icc_profile=profile)
r=subprocess.run([str(codec),'--decode',str(renamed),str(out/'renamed.tif')],capture_output=True)
assert r.returncode==0 and json.loads(r.stdout)['format']=='PNG'
with Image.open(out/'renamed.tif') as im:
    assert im.convert('RGB').tobytes()==pixels.tobytes()
    assert im.info.get('icc_profile')==profile
bad=out/'not-image.cut';bad.write_bytes(b'const value = 123;\n')
r=subprocess.run([str(codec),'--decode',str(bad),str(out/'bad.tif')],capture_output=True)
assert r.returncode!=0 and not (out/'bad.tif').exists()

# The shared seekable byte service is used by playback and thumbnail FFmpeg.
ready=out/'ready.json';ready.unlink(missing_ok=True)
proc=subprocess.Popen([str(ROOT/'portable_config/windows/media-source.exe'),'--serve',str(os.getpid()),str(ready)],
    creationflags=subprocess.CREATE_NO_WINDOW,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
http=urllib.request.build_opener(urllib.request.ProxyHandler({}))
try:
    for _ in range(100):
        if ready.exists():break
        time.sleep(.03)
    base=json.loads(ready.read_text())['base']
    for fmt,path in samples:
        url=base+str(path).encode().hex()+'/media'
        data=http.open(url,timeout=30).read()
        with Image.open(io.BytesIO(data)) as im:
            assert (im.size,im.convert('RGBA').tobytes())==decoded[fmt], 'service changed decoded pixels'
    assert http.open(base+str(renamed).encode().hex()+'/media').read()==renamed.read_bytes()
    for suffix in ['tbi','ska','wap','ai','wmf']:
        renamed_image=out/('actual-png.'+suffix);renamed_image.write_bytes(renamed.read_bytes())
        assert http.open(base+str(renamed_image).encode().hex()+'/media').read()==renamed.read_bytes()
    jpeg=out/'actual-jpeg.tbi';pixels.save(jpeg,format='JPEG',icc_profile=profile)
    assert http.open(base+str(jpeg).encode().hex()+'/media').read()==jpeg.read_bytes()
finally:
    proc.terminate();proc.wait(timeout=5)

for index,(fmt,path) in enumerate(samples+[('TBI',out/'actual-jpeg.tbi')]):
    with Player(out/('player-'+str(index)),isolate_input=True,extra_args=[str(path)]) as p:
        p.wait(lambda:p.prop('user-data/viewer/mode')=='image',timeout=20)
        p.wait(lambda:p.prop('video-params/w') is not None,timeout=20)
        assert Path(p.prop('path'))==path
print(json.dumps(dict(decoded_formats=[fmt for fmt,_ in samples],service_pixels_exact=True,
    icc_preserved=True,renamed_png_preserved=True,nonimage_rejected=True,player_open=True)))
