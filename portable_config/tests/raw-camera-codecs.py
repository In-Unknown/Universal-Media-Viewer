"""Synthetic CFA DNG validates full-resolution RGB48 and linear ICC output."""
from pathlib import Path
import struct,subprocess,json
from PIL import Image,ImageCms
from player_session import ROOT,Player
out=ROOT/'portable_config/cache/runtime/raw-camera-test';out.mkdir(parents=True,exist_ok=True)
entries=[]
def tag(n,t,count,value):entries.append((n,t,count,value))
def shorts(*v):return struct.pack('<'+'H'*len(v),*v)
def longs(*v):return struct.pack('<'+'I'*len(v),*v)
for n,v in [(256,64),(257,64),(273,0),(278,64),(279,8192)]:tag(n,4,1,longs(v))
for n,v in [(258,16),(259,1),(262,32803),(277,1),(284,1),(50711,1),(50778,21)]:tag(n,3,1,shorts(v))
tag(271,2,10,b'Synthetic\0');tag(272,2,7,b'Viewer\0');tag(50708,2,17,b'Synthetic Viewer\0')
tag(33421,3,2,shorts(2,2));tag(33422,1,4,bytes([0,1,1,2]));tag(50706,1,4,bytes([1,4,0,0]));tag(50707,1,4,bytes([1,1,0,0]));tag(50710,1,3,bytes([0,1,2]));tag(50714,4,1,longs(0));tag(50717,4,1,longs(65535))
tag(50721,10,9,b''.join(struct.pack('<ii',int(i%4==0),1) for i in range(9)));tag(50728,5,3,struct.pack('<IIIIII',1,1,1,1,1,1))
entries.sort();offset=8+2+12*len(entries)+4;extra=b'';directory=b''
for n,t,count,value in entries:
 if len(value)>4:pos=offset+len(extra);extra+=value;extra+=bytes(len(extra)%2);val=longs(pos)
 else:val=value.ljust(4,b'\0')
 directory+=struct.pack('<HHI',n,t,count)+val
pixeloffset=offset+len(extra);directory=bytearray(directory)
idx=[e[0] for e in entries].index(273);directory[idx*12+8:idx*12+12]=longs(pixeloffset)
raw=b''.join(shorts(10000+100*x+50*y) for y in range(64) for x in range(64))
source=out/'synthetic.dng';source.write_bytes(b'II*\0'+longs(8)+shorts(len(entries))+directory+longs(0)+extra+raw)
codec=ROOT/'portable_config/windows/image-codecs/viewer-image-codecs.exe';target=out/'decoded.tif'
r=subprocess.run([str(codec),'--decode',str(source),str(target)],capture_output=True);assert r.returncode==0
info=json.loads(r.stdout);assert info['format']=='RAW' and info['bits']==48 and (info['width'],info['height'])==(64,64)
with Image.open(target) as im:
 assert im.tag_v2[258]==(16,16,16)
 profile=im.info['icc_profile'];assert len(profile)>0
 # The color profile must describe linear samples (parametric gamma exactly 1).
 count=struct.unpack_from('>I',profile,128)[0];trcs={}
 for i in range(count):
  sig,off,size=struct.unpack_from('>4sII',profile,132+12*i)
  if sig in [b'rTRC',b'gTRC',b'bTRC']:
   assert profile[off:off+4]==b'para' and struct.unpack_from('>i',profile,off+12)[0]==65536
   trcs[sig]=True
 assert len(trcs)==3
# Discovery aliases must still decode actual CFA bytes at full precision.
camera_aliases='crw nrw pef sr2 srf srw mrw erf mef mos iiq 3fr dcr kdc rwl x3f'.split()
for ext in camera_aliases:
 alias=out/('synthetic.'+ext);alias.write_bytes(source.read_bytes())
 r=subprocess.run([str(codec),'--decode',str(alias),str(out/('decoded-'+ext+'.tif'))],capture_output=True)
 assert r.returncode==0,ext
 item=json.loads(r.stdout);assert item['format']=='RAW' and item['bits']==48 and (item['width'],item['height'])==(64,64),ext
# The runtime-ID regression must not relabel a WebP as linear camera output.
webp=out/'ordinary.raw';Image.new('RGB',(20,16),(80,120,160)).save(webp,format='WEBP',lossless=True)
r=subprocess.run([str(codec),'--decode',str(webp),str(out/'webp.tif')],capture_output=True);assert r.returncode==0
assert json.loads(r.stdout)['format']=='WebP' and json.loads(r.stdout)['icc_bytes']==0
renamed=out/'renamed-camera.png';renamed.write_bytes(source.read_bytes())
with Player(out/'player',isolate_input=True,extra_args=[str(renamed)]) as p:
 p.wait(lambda:p.prop('user-data/viewer/mode')=='image',20)
 assert Path(p.prop('path'))==renamed
 p.wait(lambda:p.prop('video-params/w')==64,20)
print(json.dumps(dict(full_resolution=True,rgb_bits=48,linear_icc=True,webp_not_retagged=True,player_open=True,camera_aliases=len(camera_aliases))))
