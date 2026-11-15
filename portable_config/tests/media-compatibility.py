"""Decode real fixtures and request thumbnails from Windows, not mpv screenshots."""
from pathlib import Path
import json, subprocess, shutil
from PIL import Image, ImageDraw

ROOT=Path(__file__).resolve().parents[2]
OUT=ROOT/'portable_config/cache/media-compatibility'
OUT.mkdir(parents=True,exist_ok=True)
im=Image.new('RGB',(384,240),'#25384d')
d=ImageDraw.Draw(im);d.rectangle((20,20,180,200),fill='#ffb443');d.ellipse((160,30,350,220),fill='#66dcb1')
cases=[]
def picture(name,fmt,source=im,**kwargs):
    path=OUT/name;source.save(path,format=fmt,**kwargs);cases.append((path,'image'))
for quality in (10,85,100):picture(f'jpeg-q{quality}.jpg','JPEG',quality=quality)
picture('progressive.jfif','JPEG',progressive=True,quality=90)
picture('cmyk.jpe','JPEG',source=im.convert('CMYK'))
for ext in ('jif','jfi'):picture('alias.'+ext,'JPEG')
picture('rgb.png','PNG');picture('palette.png','PNG',source=im.quantize(32))
picture('alpha.png','PNG',source=im.convert('RGBA'))
picture('gray16.png','PNG',source=im.convert('L').convert('I;16'))
picture('rgb.bmp','BMP');picture('still.gif','GIF');picture('still.webp','WEBP',lossless=True)
picture('rgb.tiff','TIFF',compression='tiff_lzw');picture('rgb.tga','TGA')
picture('rgb.pcx','PCX');picture('rgb.ppm','PPM');picture('gray.pgm','PPM',source=im.convert('L'))
picture('mono.pbm','PPM',source=im.convert('1'));picture('rgb.ico','ICO')
for ext,fmt in [('jp2','JPEG2000'),('avif','AVIF'),('qoi','QOI')]:
    try:picture('modern.'+ext,fmt)
    except (KeyError,OSError):pass
svg=OUT/'vector.svg';shutil.copyfile(ROOT/'portable_config/icons/image.svg',svg);cases.append((svg,'image'))
ffmpeg=shutil.which('ffmpeg');assert ffmpeg
def encode(name,codec,extra=()):
    path=OUT/name
    cmd=[ffmpeg,'-v','error','-nostdin','-y','-f','lavfi','-i','testsrc2=size=384x240:rate=12','-t','2','-an','-c:v',codec,*extra,str(path)]
    result=subprocess.run(cmd,capture_output=True,timeout=45)
    if result.returncode:raise RuntimeError(result.stderr.decode(errors='replace'))
    cases.append((path,'video'))
encode('legacy-mpeg4.avi','mpeg4');encode('mjpeg.avi','mjpeg');encode('lossless.avi','ffv1')
encode('realmedia.rmvb','rv20',('-f','rm'));encode('mpeg1.mpg','mpeg1video',('-r','25'))
encode('h264.mp4','libx264',('-preset','ultrafast'));encode('hevc10.mkv','libx265',('-preset','ultrafast','-pix_fmt','yuv420p10le','-x265-params','log-level=error'))
encode('vp9.webm','libvpx-vp9',('-deadline','realtime'));encode('windows.wmv','wmv2')
for ext,codec in [('wav','pcm_s16le'),('mp3','libmp3lame'),('flac','flac')]:
    path=OUT/('audio.'+ext)
    subprocess.run([ffmpeg,'-v','error','-nostdin','-y','-f','lavfi','-i','sine=frequency=440:duration=1','-c:a',codec,str(path)],check=True,timeout=15)
    cases.append((path,'audio'))
cover=OUT/'cover.mp3'
subprocess.run([ffmpeg,'-v','error','-nostdin','-y','-i',str(OUT/'audio.wav'),'-i',str(OUT/'jpeg-q85.jpg'),'-map','0:a','-map','1:v','-c:a','libmp3lame','-c:v','copy','-disposition:v','attached_pic',str(cover)],check=True,timeout=15)
cases.append((cover,'audio'))
report=[]
for path,kind in cases:
    result=subprocess.run([str(ROOT/'mpv.com'),'--config-dir='+str(ROOT/'portable_config'),'--load-scripts=no','--script='+str(ROOT/'portable_config/scripts/viewer-svg.lua'),'--autocreate-playlist=no','--vo=null','--ao=null','--frames=1','--length=.1','--image-display-duration=.01',str(path)],capture_output=True,timeout=20)
    output=(result.stdout+result.stderr).decode(errors='replace')
    decoded=result.returncode==0 and ('VO:' in output if kind!='audio' else 'AO:' in output)
    probe=subprocess.run([str(ROOT/'portable_config/tests/shell-media-probe.exe'),str(path),str(OUT/(path.name+'-shell'))],capture_output=True,timeout=25)
    text=probe.stdout.decode(errors='replace')
    row={'file':path.name,'kind':kind,'decode':decoded,'thumbnail':probe.returncode==0,'shell':text.strip()}
    if not decoded:row['decode_error']=output[-2000:]
    report.append(row);print(path.name,'decode',decoded,'thumbnail',row['thumbnail'],flush=True)
(OUT/'report.json').write_text(json.dumps(report,indent=2,ensure_ascii=False),encoding='utf-8')
print('REPORT',OUT/'report.json',flush=True)
