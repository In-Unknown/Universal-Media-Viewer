"""Actual stream type, album art small icons, and nested folder preview probes."""
from pathlib import Path
import subprocess,os,re,json,shutil
from PIL import Image,ImageChops,ImageStat
ROOT=Path(__file__).resolve().parents[2];OUT=ROOT/'task-records/shell-covers';OUT.mkdir(parents=True,exist_ok=True)
WORKER=ROOT/'portable_config/windows/cover-worker.exe';PROBE=ROOT/'portable_config/tests/shell-media-probe.exe'
CACHE=ROOT/'portable_config/cache/covers-v2'
audio=OUT/'audio-only.mp4'
temporary=audio.with_suffix('.tmp')
subprocess.run(['ffmpeg','-v','error','-y','-f','lavfi','-i','sine=duration=1','-c:a','aac','-f','mp4',str(temporary)],check=True,timeout=15)
temporary.replace(audio)
subprocess.run([str(WORKER),'--ensure',str(audio)],timeout=30)
result=subprocess.run([str(PROBE),str(audio),str(OUT/'audio-only'),'icon-only'],capture_output=True,check=True,timeout=10)
text=result.stdout.decode(errors='replace');audio_key=re.search(r'covers-v2\\([a-f0-9]{64})\.shell\.ico',text);assert audio_key,text
assert (CACHE/(audio_key[1]+'.kind')).read_bytes().decode('utf-16-le')=='audio'
cover=OUT/'album.mp3';shutil.copyfile(ROOT/'portable_config/cache/media-compatibility/cover.mp3',cover)
subprocess.run([str(WORKER),'--ensure',str(cover)],check=True,timeout=30)
result=subprocess.run([str(PROBE),str(cover),str(OUT/'album'),'icon-only'],capture_output=True,check=True,timeout=10)
text=result.stdout.decode(errors='replace');key=re.search(r'covers-v2\\([a-f0-9]{64})\.shell\.ico',text);assert key,text
icon=Image.open(CACHE/(key[1]+'.ico'));icon=icon.ico.getimage((32,32)).convert('RGBA')
assert icon.getpixel((0,0))[3]==0 and icon.getpixel((16,16))[3]>0
icon.save(OUT/'album-details.png')
# Verify the actual Shell return, not just the worker's cached ICO.
assert re.search(r'shell-location=.*'+key[1]+r'\.shell\.ico',text),text
expected=Image.new('RGBA',(32,32),'white')
expected.alpha_composite(Image.open(CACHE/(key[1]+'.ico')).ico.getimage((16,16)).convert('RGBA'),(8,8))
error=ImageStat.Stat(ImageChops.difference(expected.convert('RGB'),Image.open(OUT/'album-icon.bmp').convert('RGB')))
assert max(error.mean)<1,error.mean
subprocess.run([str(PROBE),str(cover),str(OUT/'album'),'thumbnail-only'],check=True,timeout=35)
folder=OUT/'parent'/'nested';folder.mkdir(parents=True,exist_ok=True)
video=folder/'movie.mp4';shutil.copyfile(ROOT/'portable_config/cache/player-controls/video.mp4',video)
subprocess.run([str(WORKER),'--ensure',str(video)],check=True,timeout=35)
subprocess.run([str(PROBE),str(video),str(OUT/'video'),'thumbnail-only'],check=True,timeout=35)
parents={}
for directory in (folder,folder.parent):
 r=subprocess.run([str(PROBE),str(directory),str(OUT/directory.name),'thumbnail-only'],capture_output=True,timeout=35)
 parents[directory.name]={'returncode':r.returncode,'result':r.stdout.decode(errors='replace').strip()}
report={'audio_mp4_kind':'audio','album_details':'embedded cover with rounded alpha','folders':parents}
(OUT/'report.json').write_text(json.dumps(report,indent=2));print(json.dumps(report,indent=2))
