"""Audio buffering is file-local; transport controls and video settings survive."""
import json,subprocess,time
from player_session import Player,ROOT
out=ROOT/'portable_config/cache/runtime/audio-buffer-policy';out.mkdir(parents=True,exist_ok=True)
ffmpeg=ROOT/'portable_config/windows/ffmpeg/bin/ffmpeg.exe'
audio=out/'tone.wav';video=out/'video.mp4'
subprocess.run([str(ffmpeg),'-v','error','-y','-f','lavfi','-i','sine=duration=30',str(audio)],check=True)
subprocess.run([str(ffmpeg),'-v','error','-y','-f','lavfi','-i','color=s=64x48:r=5:d=30',
                '-f','lavfi','-i','sine=duration=30','-c:v','libx264','-c:a','aac',str(video)],check=True)
report=[]
for configured in (.2,1.5):
    with Player(out/str(configured),isolate_input=True,extra_args=['--mute=yes','--audio-buffer='+str(configured),str(audio)]) as p:
        p.wait(lambda:p.prop('user-data/viewer/mode')=='audio' and p.prop('audio-pts') is not None)
        assert p.prop('audio-buffer')==max(1,configured)
        p.cmd('set_property','pause',False)
        p.wait(lambda:(p.prop('time-pos') or 0)>.3)
        p.cmd('set_property','pause',True);time.sleep(.1);pos=p.prop('time-pos');time.sleep(.3)
        assert abs(p.prop('time-pos')-pos)<.03,'Pause did not hold position'
        p.cmd('seek',10,'absolute+exact');p.wait(lambda:abs((p.prop('time-pos') or 0)-10)<.1)
        p.cmd('set_property','pause',False);p.wait(lambda:(p.prop('time-pos') or 0)>10.3)
        p.cmd('loadfile',str(video));p.wait(lambda:p.prop('user-data/viewer/mode')=='video')
        assert p.prop('audio-buffer')==configured,'Audio buffer leaked into video'
        report.append({'configured':configured,'audio':max(1,configured),'video':configured,'pause_seek_resume':True})
(out/'report.json').write_text(json.dumps(report,indent=2),encoding='utf8')
print(json.dumps(report))
