"""Synthetic pixels, content routing, player and covers for additional pictures."""
from pathlib import Path
import json,struct,subprocess,io,os,time,urllib.request,shutil,tempfile
from PIL import Image
from player_session import ROOT,Player
out=ROOT/'portable_config/cache/runtime/extra-picture-formats';out.mkdir(parents=True,exist_ok=True)
ff=ROOT/'portable_config/windows/ffmpeg/bin/ffmpeg.exe';magick=Path('C:/msys64/mingw64/bin/magick.exe')
pattern=Image.new('RGB',(32,24))
for y in range(24):
 for x in range(32):pattern.putpixel((x,y),(x*7,y*9,(x+y)*4))
png=out/'reference.png';pattern.save(png);samples=[]
def make_magick(fmt,ext):
 path=out/('fixture.'+ext);r=subprocess.run([str(magick),str(png),fmt+':'+str(path)],capture_output=True);assert r.returncode==0,'fixture generation failed: '+fmt
 return path
samples += [('DDS',make_magick('DDS','dds'),None)]
xwd=out/'fixture.xwd';xwd.write_bytes(struct.pack('>25I',100,7,2,24,32,24,0,0,32,0,32,32,128,4,0xff0000,0xff00,0xff,8,256,0,32,24,0,0,0)+b''.join(bytes([b,g,r,0]) for r,g,b in pattern.getdata()));samples.append(('XWD',xwd,pattern))
for ext,fmt in [('rgb','SGI'),('rgba','SGI'),('bw','SGI'),('targa','TGA')]:samples.append((ext,make_magick(fmt,ext),pattern))
# Lossless JPEG-LS, not a JPEG suffix rename.
jls=out/'fixture.jls';r=subprocess.run([str(ff),'-v','error','-y','-i',str(png),'-c:v','jpegls',str(jls)],capture_output=True);assert r.returncode==0;samples.append(('JLS',jls,pattern))
# IFF PBM: original bytes are RGB palette indices and even-length rows.
w,h=32,24
pal=bytes(v for i in range(256) for v in (i,255-i,(i*3)%256));indices=bytes((x+y*7)%256 for y in range(h) for x in range(w))
def chunk(tag,data):return tag+struct.pack('>I',len(data))+data+bytes(len(data)%2)
bmhd=struct.pack('>HHhhBBBBHBBhh',w,h,0,0,8,0,0,0,0,1,1,w,h)
body=b'PBM '+chunk(b'BMHD',bmhd)+chunk(b'CMAP',pal)+chunk(b'BODY',indices)
lbm=out/'fixture.lbm';lbm.write_bytes(b'FORM'+struct.pack('>I',len(body))+body)
indexed=Image.frombytes('P',(w,h),indices);indexed.putpalette(pal);samples.append(('LBM',lbm,indexed.convert('RGB')))
# Alias PIX and BRender PIX are separate encodings sharing an extension.
alias=out/'alias.pix';alias.write_bytes(struct.pack('>5H',w,h,0,0,24)+b''.join(bytes([1,b,g,r]) for r,g,b in pattern.getdata()));samples.append(('Alias PIX',alias,pattern))
header=bytes([6,0,0])+struct.pack('>HH',w,h)+bytes(4);data=pattern.tobytes()
brender=out/'brender.pix';brender.write_bytes(struct.pack('>6I',0x12,8,2,2,3,len(header))+header+struct.pack('>4I',0x21,len(data),0,0)+data);samples.append(('BRender PIX',brender,pattern))
# Uncompressed Pictor, with a 6-bit RGB palette.
pic=out/'fixture.pic';pal6=bytes(v for i in range(256) for v in (i//4,(255-i)//4,((i*3)%256)//4))
pic.write_bytes(struct.pack('<5HB',0x1234,w,h,0,0,8)+b'\xff\xff'+struct.pack('<HH',4,768)+pal6+b'\0\0'+b''.join(indices[y*w:(y+1)*w] for y in reversed(range(h))))
expected=Image.frombytes('P',(w,h),indices);expected.putpalette(bytes((v<<2)|(v>>4) for v in pal6));samples.append(('Pictor',pic,expected.convert('RGB')))
pic_rle=out/'compressed.pic';payload=b''.join(indices[y*w:(y+1)*w] for y in reversed(range(h)))
pic_rle.write_bytes(pic.read_bytes()[:785]+struct.pack('<HHHB',1,len(payload)+5,len(payload),255)+payload)
samples.append(('Pictor RLE',pic_rle,expected.convert('RGB')))
# GEM monochrome, literal packets; same bytes under .gem and .img.
gemdata=struct.pack('>8H',1,8,1,1,1,1,w,h)+b''.join(b'\x80\x04'+bytes([0x33,0x55,0xaa,0xcc]) for _ in range(h))
gem_expected=Image.new('RGB',(w,h))
for y in range(h):
 for x in range(w):gem_expected.putpixel((x,y),(0,0,0) if [0x33,0x55,0xaa,0xcc][x//8]&(128>>(x%8)) else (255,255,255))
for ext in ['gem','img']:
 path=out/('fixture.'+ext);path.write_bytes(gemdata);samples.append((ext,path,gem_expected))
# FITS 8-bit primary HDU, maximum dynamic range, bottom-up source rows.
def card(key,value):return (key.ljust(8)+'= '+str(value).rjust(20)).ljust(80).encode()
fits_header=b''.join([card('SIMPLE','T'),card('BITPIX',8),card('NAXIS',2),card('NAXIS1',w),card('NAXIS2',h),b'END'.ljust(80)])
fits_header=fits_header.ljust(2880,b' ')
fits_pixels=bytes((x*255)//(w-1) for y in range(h) for x in range(w));fits_expected=Image.frombytes('L',(w,h),fits_pixels).convert('RGB')
for ext in ['fits','fit','fts']:
 path=out/('fixture.'+ext);path.write_bytes(fits_header+fits_pixels+bytes((-len(fits_pixels))%2880));samples.append((ext,path,fits_expected))
# JPEG XR alias uses a true JPEG XR fixture from the prerequisite test.
hdp=out/'fixture.hdp';shutil.copyfile(ROOT/'portable_config/cache/runtime/legacy-codecs-test/sample.wdp',hdp);samples.append(('HDP',hdp,Image.new('RGB',(32,24),(40,120,200))))
ready=out/'ready.json';ready.unlink(missing_ok=True)
proc=subprocess.Popen([str(ROOT/'portable_config/windows/media-source.exe'),'--serve',str(os.getpid()),str(ready)],creationflags=subprocess.CREATE_NO_WINDOW,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
http=urllib.request.build_opener(urllib.request.ProxyHandler({}));report=[]
try:
 for _ in range(100):
  if ready.exists():break
  time.sleep(.03)
 base=json.loads(ready.read_text())['base']
 for index,(name,path,expected) in enumerate(samples):
  # A fake PNG suffix tests the actual encoded-byte route as well.
  variants=[path]
  renamed=out/('renamed-'+str(index)+'.png');renamed.write_bytes(path.read_bytes());variants.append(renamed)
  for actual in variants:
   url=base+str(actual).encode().hex()+'/media';payload=http.open(url,timeout=30).read();stream=out/('stream-'+str(index)+'.bin');stream.write_bytes(payload)
   decoded=out/('decoded-'+str(index)+'.png')
   r=subprocess.run([str(ff),'-v','error','-y','-i',str(stream),'-frames:v','1','-update','1',str(decoded)],capture_output=True,timeout=30)
   (out/('decode-'+str(index)+'.log')).write_bytes(r.stderr)
   assert r.returncode==0,'decode failed: '+name
   with Image.open(decoded) as im:
    assert im.size==(32,24),'dimensions: '+name
    if expected is not None:assert im.convert('RGB').tobytes()==expected.tobytes(),'pixels: '+name
  report.append(name)
 # Known PNG/JPEG bytes must win for every new suffix, including ambiguous names.
 extensions='dds jls xwd lbm targa rgb rgba bw hdp crw nrw pef sr2 srf srw mrw erf mef mos iiq 3fr dcr kdc rwl x3f fits fit fts gem img pix pic'.split()
 for encoding in ['PNG','JPEG']:
  b=io.BytesIO();pattern.save(b,format=encoding);data=b.getvalue()
  for ext in extensions:
   path=out/('renamed-'+encoding+'.'+ext);path.write_bytes(data)
   assert http.open(base+str(path).encode().hex()+'/media',timeout=15).read()==data
finally:proc.terminate();proc.wait(timeout=5)
for index,(name,path,_) in enumerate(samples):
 with Player(out/('player-'+str(index)),isolate_input=True,extra_args=[str(path)]) as p:
  p.wait(lambda:p.prop('video-params/w')==32 and p.prop('video-params/h')==24,timeout=30)
  p.wait(lambda:p.prop('user-data/viewer/mode')=='image',timeout=10)
  assert Path(p.prop('path'))==path
with tempfile.TemporaryDirectory(prefix='mpv-extra-picture-') as directory:
 for index,(name,source,_) in enumerate(samples):
  path=Path(directory)/(str(index)+source.suffix);shutil.copyfile(source,path)
  r=subprocess.run([str(ROOT/'portable_config/windows/cover-worker.exe'),'--icon',str(path)],capture_output=True,timeout=45)
  assert r.returncode==0,'thumbnail failed: '+name
  with Image.open(Path(r.stdout.decode()).with_suffix('.png')) as im:
   assert im.width>0 and im.height>0 and im.width*24==im.height*32,'thumbnail aspect: '+name
# Reject text under ambiguous extensions and incomplete legacy image packets.
helper=ROOT/'portable_config/windows/document-codecs/viewer-document-codecs.exe'
if not helper.exists():helper=ROOT/'portable_config/windows/document-runtime/viewer-document-codecs.exe'
invalid=[b'not an image',gemdata[:-1],gemdata[:16],alias.read_bytes()[:-1],brender.read_bytes()[:40],pic.read_bytes()[:12],pic.read_bytes()[:-1],pic_rle.read_bytes()[:-1]]
for index,data in enumerate(invalid):
 path=out/('invalid-'+str(index)+'.img');path.write_bytes(data)
 r=subprocess.run([str(helper),'--decode',str(path),str(out/('invalid-'+str(index)+'.tif'))],capture_output=True,timeout=30)
 assert r.returncode!=0,'invalid payload accepted: '+str(index)
print(json.dumps(dict(formats=report,pixels_exact_except_lossy_dds=True,renamed_png_jpeg_cases=64,players=True,thumbnails=True,invalid_payloads=len(invalid))))
