"""Opening a real video refreshes exactly two ancestor folder covers.

Seed red folder covers, replace the video with a green version, then let the
full player trigger the repair. No command is sent to request the repair.
"""
import argparse,json,subprocess,time,uuid
from pathlib import Path
import numpy as np
from PIL import Image
from player_session import Player,ROOT

parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--output',type=Path,required=True)
args=parser.parse_args();out=args.output.resolve();out.mkdir(parents=True,exist_ok=True)
fixture=out/uuid.uuid4().hex[:8];higher=fixture/'higher';grand=higher/'grand';parent=grand/'parent'
parent.mkdir(parents=True);video=parent/'movie.mp4'
probe=out/'folder-probe.exe';worker=ROOT/'portable_config/windows/cover-worker.exe'
subprocess.run(['C:/msys64/mingw64/bin/g++.exe','-std=c++17','-municode','-O2','-static',
    str(ROOT/'portable_config/tests/folder-thumbnail-cache.cpp'),'-o',str(probe),
    '-lole32','-luuid','-lshlwapi','-lshell32','-ladvapi32','-lwindowscodecs','-lbcrypt','-lgdi32'],check=True,capture_output=True)
def capture(folder,name,mode):
    path=out/(name+'.png')
    subprocess.run([str(probe),str(folder),str(path),mode],check=True,capture_output=True,timeout=20)
    return np.asarray(Image.open(path).convert('RGBA'))
def encode(color):
    subprocess.run([str(ROOT/'portable_config/windows/ffmpeg/bin/ffmpeg.exe'),'-v','error','-nostdin','-y',
        '-f','lavfi','-i',f'color={color}:s=320x180:r=2:d=2',
        '-c:v','libx264','-preset','ultrafast','-pix_fmt','yuv420p',str(video)],check=True,timeout=20)

encode('red');subprocess.run([str(worker),'--ensure',str(video)],check=True,timeout=40)
before={name:capture(folder,name+'-before','refresh') for name,folder in [('parent',parent),('grand',grand),('higher',higher)]}
encode('lime')
stale={name:capture(folder,name+'-stale','cached') for name,folder in [('parent',parent),('grand',grand),('higher',higher)]}
report={'fixture':str(fixture),'stale_matches':{name:bool(np.array_equal(before[name],stale[name])) for name in before}}
assert all(report['stale_matches'].values()),'Fixture did not retain stale folder covers'
started=time.perf_counter()
with Player(out/'player',isolate_input=True,extra_args=[str(video)]) as p:
    p.wait(lambda:(p.prop('user-data/viewer/folder-preview') or {}).get('refreshed')==2,60)
    report['status']=p.prop('user-data/viewer/folder-preview');report['elapsed_ms']=(time.perf_counter()-started)*1000
    assert report['status']['ok'] and report['status']['video_refreshed'],report
    assert p.prop('path')==str(video), 'Refresh must not change playback identity'
after={name:capture(folder,name+'-after','cached') for name,folder in [('parent',parent),('grand',grand),('higher',higher)]}
report['changed_pixels']={name:int(np.sum(np.any(before[name]!=after[name],axis=2))) for name in before}
assert report['changed_pixels']['parent']>100,report
assert report['changed_pixels']['grand']>100,report
assert report['changed_pixels']['higher']==0,report
for name in ['parent']:
    a=after[name].astype(int)
    assert np.sum((a[:,:,1]>a[:,:,0]+40)&(a[:,:,1]>a[:,:,2]+40))>100,(name,'Green video missing from new cover')
# Windows may show a generic child-folder glyph in the grandparent instead of
# recursively embedding the movie. Re-extraction must respect that Shell policy.
png=out/'ordinary.png';Image.new('RGB',(320,180),'blue').save(png)
with Player(out/'image-player',isolate_input=True,extra_args=[str(png)]) as p:
    p.wait(lambda:p.prop('video-params') is not None)
    time.sleep(1)
    assert p.prop('user-data/viewer/folder-preview') is None,'Image triggered video-only folder refresh'
report['image_skipped']=True
(out/'report.json').write_text(json.dumps(report,indent=2),encoding='utf-8')
print(json.dumps(report,indent=2),flush=True)
