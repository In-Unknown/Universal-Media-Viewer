"""Full-config native scene integration; all media generated locally.

Reports real commands and rendered pixels, not script callback cadence.
Windows Graphics Capture is a separate compositor-level regression.
"""
import json, os, subprocess, sys, time
from pathlib import Path
from PIL import Image, ImageDraw

ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/'portable_config/tests'))
from player_session import Player

out=ROOT/'portable_config/cache/native-build/viewer-scene-test'
media=out/'media';media.mkdir(parents=True,exist_ok=True)
photo=Image.new('RGB',(960,640),(30,75,120))
draw=ImageDraw.Draw(photo)
draw.ellipse((320,160,640,480),fill=(235,40,40))
photo.save(media/'source.png')
Image.new('RGB',(400,400),(235,40,40)).save(media/'cover.jpg')
ffmpeg=Path('C:/msys64/mingw64/bin/ffmpeg.exe')
env=os.environ.copy();env['PATH']=str(ffmpeg.parent)+';'+env['PATH']
def generate(args,destination):
    if destination.exists():return
    result=subprocess.run([str(ffmpeg),'-hide_banner','-loglevel','error','-y',*args,str(destination)],
                          capture_output=True,env=env)
    assert result.returncode==0,result.stderr.decode(errors='replace')[-600:]
generate(['-f','lavfi','-i','testsrc2=size=960x640:rate=30','-t','2','-c:v','libx264','-pix_fmt','yuv420p'],media/'source.mp4')
generate(['-f','lavfi','-i','sine=frequency=440:duration=8','-i',str(media/'cover.jpg'),
          '-map','0:a','-map','1:v','-c:a','flac','-c:v','copy','-disposition:v','attached_pic'],media/'source.flac')
exe=ROOT/'portable_config/cache/native-build/core-scene-build-runtime/mpv.exe'
report=[]
for mode,extension in [('image','png'),('video','mp4'),('audio','flac')]:
    if len(sys.argv)>1 and sys.argv[1]!=mode:continue
    directory=out/mode
    with Player(directory,geometry='1100x800+20+20',executable=exe,extra_args=[
        '--viewer-scenes=yes','--vo=gpu-next','--gpu-api=d3d11',str(media/('source.'+extension))]) as player:
        player.wait(lambda:player.prop('user-data/viewer/mode')==mode)
        def ready():
            s=player.cmd('viewer-scene-status')
            return s if s['presented']>0 and s['window-shown'] else None
        try:first=player.wait(ready)
        except AssertionError:
            print(mode,'startup',json.dumps(player.cmd('viewer-scene-status')),flush=True)
            raise
        shot=directory/'initial.png';player.cmd('screenshot-to-file',str(shot),'window')
        player.wait(shot.exists)
        image=Image.open(shot).convert('RGB')
        assert len(image.getcolors(image.width*image.height))>100,'Empty or flat startup frame'
        states=[first]
        for property,value in [('window-maximized',True),('window-maximized',False),
                               ('fullscreen',True),('fullscreen',False),
                               ('window-minimized',True),('window-minimized',False)]:
            epoch=player.cmd('viewer-scene-status')['window_epoch']
            player.cmd('set_property',property,value)
            player.wait(lambda:player.prop(property)==value)
            if property=='window-minimized' and value:continue
            try:
                player.wait(lambda:player.cmd('viewer-scene-status')['window_epoch']>epoch)
                states.append(player.wait(ready))
            except AssertionError:
                print(mode,property,value,json.dumps(player.cmd('viewer-scene-status')),flush=True)
                raise
        assert max(s['gpu_frames'] for s in states)<=3
        report.append(dict(mode=mode,width=image.width,height=image.height,states=states))
    log=(directory/'player.log').read_text(encoding='utf8',errors='replace')
    assert 'cannot bypass enabled viewer scene' not in log
    assert 'Lua error' not in log
    assert 'Error running' not in log
    print('PASS full-config',mode,'startup pixels, native mode transitions, bounded resources',flush=True)
(out/'report.json').write_text(json.dumps(report,indent=2),encoding='utf8')
