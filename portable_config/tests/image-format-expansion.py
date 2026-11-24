"""Synthetic picture-format acceptance; no user media is read."""
from pathlib import Path
import ctypes as C, struct, subprocess, json, shutil, os, io, urllib.request, time
from PIL import Image
from player_session import ROOT,Player
out=ROOT/'portable_config/cache/runtime/picture-formats';out.mkdir(parents=True,exist_ok=True)
helper=ROOT/'portable_config/windows/document-codecs/viewer-document-codecs.exe'
magick=Path('C:/msys64/mingw64/bin/magick.exe')
# Both Illustrator interchange representations, using the same red rectangle.
eps=out/'postscript.ai';eps.write_text('%!PS-Adobe-3.0 EPSF-3.0\n%%BoundingBox: 0 0 144 72\n1 0 0 setrgbcolor 0 0 144 72 rectfill\nshowpage\n%%EOF\n')
objects=[b'<< /Type /Catalog /Pages 2 0 R >>',b'<< /Type /Pages /Kids [3 0 R] /Count 1 >>',b'<< /Type /Page /Parent 2 0 R /MediaBox [0 0 144 72] /Resources << >> /Contents 4 0 R >>']
stream=b'1 0 0 rg 0 0 144 72 re f';objects.append(b'<< /Length '+str(len(stream)).encode()+b' >>\nstream\n'+stream+b'\nendstream')
data=b'%PDF-1.4\n';offsets=[0]
for i,obj in enumerate(objects,1):offsets.append(len(data));data+=str(i).encode()+b' 0 obj\n'+obj+b'\nendobj\n'
xref=len(data);data+=b'xref\n0 5\n0000000000 65535 f \n'+b''.join(f'{x:010d} 00000 n \n'.encode() for x in offsets[1:]);data+=f'trailer\n<< /Size 5 /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF'.encode()
pdfai=out/'pdf-compatible.ai';pdfai.write_bytes(data)
# Windows Metafile with a placeable envelope, constructed through native GDI.
g=C.WinDLL('gdi32');g.CreateMetaFileW.argtypes=[C.c_wchar_p];g.CreateMetaFileW.restype=C.c_void_p
g.CloseMetaFile.argtypes=[C.c_void_p];g.CloseMetaFile.restype=C.c_void_p
g.DeleteMetaFile.argtypes=[C.c_void_p]
for name in ['SetMapMode','SetWindowExtEx','CreateSolidBrush','SelectObject','Rectangle','DeleteObject']:
    getattr(g,name).restype=C.c_void_p if name in ['CreateSolidBrush','SelectObject'] else C.c_int
g.SetMapMode.argtypes=[C.c_void_p,C.c_int];g.SetWindowExtEx.argtypes=[C.c_void_p,C.c_int,C.c_int,C.c_void_p]
g.CreateSolidBrush.argtypes=[C.c_uint];g.SelectObject.argtypes=[C.c_void_p,C.c_void_p]
g.Rectangle.argtypes=[C.c_void_p,C.c_int,C.c_int,C.c_int,C.c_int];g.DeleteObject.argtypes=[C.c_void_p]
wmf=out/'sample.wmf';dc=g.CreateMetaFileW(str(wmf));assert dc
g.SetMapMode(dc,8);g.SetWindowExtEx(dc,144,72,None);brush=g.CreateSolidBrush(255);old=g.SelectObject(dc,brush);g.Rectangle(dc,0,0,144,72);g.SelectObject(dc,old);g.DeleteObject(brush);mf=g.CloseMetaFile(dc);g.DeleteMetaFile(mf)
header=struct.pack('<IHhhhhHI',0x9ac6cdd7,0,0,0,144,72,72,0);checksum=0
for v in struct.unpack('<10H',header):checksum^=v
wmf.write_bytes(header+struct.pack('<H',checksum)+wmf.read_bytes())
# Raw fax rows use the conventional 1728-column Group 3 width.
faxpng=out/'fax.png';im=Image.new('1',(1728,48),1)
for y in range(48):
 for x in range(300,700):im.putpixel((x,y),0)
im.save(faxpng);fax=out/'sample.g3'
r=subprocess.run([str(magick),str(faxpng),'G3:'+str(fax)],capture_output=True);assert r.returncode==0
samples=[('AI-PS',eps),('AI-PDF',pdfai),('WMF',wmf),('G3',fax)]
results={}
for fmt,path in samples:
 target=out/(fmt+'.tif');target.unlink(missing_ok=True)
 # Portable runtime must work with no toolchain on PATH.
 env=os.environ.copy();env['PATH']=os.environ['SystemRoot']+'/System32'
 r=subprocess.run([str(helper),'--decode',str(path),str(target)],capture_output=True,env=env,timeout=60)
 (out/(fmt+'.log')).write_bytes(r.stdout+r.stderr)
 assert r.returncode==0,'decoder failed: '+fmt
 with Image.open(target) as decoded:
  rgb=decoded.convert('RGB');size=rgb.size
  if fmt.startswith('AI') or fmt=='WMF':
   pixel=rgb.getpixel((size[0]//2,size[1]//2));assert pixel[0]>240 and pixel[1]<15 and pixel[2]<15,(fmt,pixel)
  if fmt=='WMF':assert size==(288,144),'metafile dimensions changed'
  if fmt=='G3':
   assert size[0]==1728 and size[1]>=48,(fmt,size)
   assert rgb.crop((0,0,1728,48)).tobytes()==im.convert('RGB').tobytes(),'fax pixels changed'
  results[fmt]={'size':size,'pixel_oracle':True}
# Reject misleading filenames and truncated content without publishing an output.
for suffix in ['ai','wmf','g3']:
 bad=out/('bad.'+suffix);bad.write_bytes(b'const value = 123;');target=out/('bad-'+suffix+'.tif');target.unlink(missing_ok=True)
 r=subprocess.run([str(helper),'--decode',str(bad),str(target)],capture_output=True,timeout=60)
 assert r.returncode!=0 and not target.exists(),'nonimage accepted: '+suffix
for fmt,path in samples:
 with Player(out/('player-'+fmt),isolate_input=True,extra_args=[str(path)]) as player:
  player.wait(lambda:player.prop('user-data/viewer/mode')=='image',timeout=30)
  player.wait(lambda:player.prop('video-params/w') is not None,timeout=30)
  assert Path(player.prop('path'))==path
print(json.dumps({'formats':results,'isolated_players':True,'portable_runtime':True,'nonimage_rejected':True}))
