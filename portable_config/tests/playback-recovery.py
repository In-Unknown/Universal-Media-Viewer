"""Real seeks and presented frames across missing video timestamps, with/without audio."""
import json, subprocess, time
from PIL import Image
from player_session import Player, ROOT

out=ROOT/'portable_config/cache/playback-recovery'
out.mkdir(parents=True,exist_ok=True)
def make(name,selection,audio=True,audio_gap=False):
    f=out/(name+'.mkv')
    args=['ffmpeg','-v','error','-y','-f','lavfi','-i','testsrc2=s=320x240:r=25:d=10']
    if audio:args+=['-f','lavfi','-i','sine=frequency=880:duration=10']
    args+=['-vf',"select='"+selection+"'",'-fps_mode','vfr','-c:v','libx264','-g','25','-bf','0']
    if audio:
        args+=['-c:a','pcm_s16le']
        if audio_gap:args+=['-af',"aselect='not(between(t,2,6))'"]
    subprocess.run(args+[str(f)],check=True,timeout=20)
    return f
media=[('middle',make('gap-audio',"not(between(t,2,6))"),3),
       ('silent',make('gap-video',"not(between(t,2,6))",False),3),
       ('both',make('audio-gap',"not(between(t,2,6))",True,True),3),
       ('leading',make('leading',"gte(t,3)"),1.5),
       ('trailing',make('trailing',"lt(t,3)"),6)]
report=[]
with Player(out/'regression') as p:
    for name,file,target in media:
        p.cmd('loadfile',str(file))
        p.wait(lambda:(p.prop('user-data/viewer/decode-health') or {}).get('source')==str(file) and p.prop('user-data/viewer/decode-health').get('status')=='complete')
        h=p.prop('user-data/viewer/decode-health');assert h['gaps'] and any(r[3]&128 for r in h['runs']),h
        p.wait(lambda:(p.prop('user-data/viewer/recovery') or {}).get('enabled'))
        assert p.prop('vd-lavc-o')['err_detect']=='ignore_err' and p.prop('vd-lavc-show-all')
        p.cmd('script-message-to','viewer_recovery','seek-percent',str(target/p.prop('duration')*100),'exact')
        p.wait(lambda:abs(p.prop('time-pos')-target)<.06)
        p.wait(lambda:(p.prop('user-data/viewer/recovery-state') or {}).get('gap'))
        p.cmd('script-message-to','modernz','osc-visibility','always','yes');time.sleep(.15)
        shot=out/'regression'/(name+'.png');p.cmd('screenshot-to-file',str(shot),'window')
        im=Image.open(shot).convert('RGB');area=im.crop((int(im.width*.1),int(im.height*.2),int(im.width*.3),int(im.height*.35)))
        assert max(max(v) for v in area.getdata())<4,'Missing picture must not show a frozen previous frame'
        p.cmd('set_property','pause',False);start=time.monotonic();samples=[]
        while time.monotonic()-start<1.1:
            samples.append([time.monotonic()-start,p.prop('time-pos')]);time.sleep(.10)
        p.cmd('set_property','pause',True)
        assert samples[-1][1]-samples[0][1]>.75,(name,samples)
        assert all(-.001<=b[1]-a[1]<.35 for a,b in zip(samples,samples[1:])),(name,samples)
        # Pausing a missing frame must pause the actual media clock, not just UI.
        stopped=p.prop('time-pos');time.sleep(.15);assert abs(p.prop('time-pos')-stopped)<.05
        report.append({'kind':name,'gaps':h['gaps'],'seek_target':target,'clock_samples':samples})
        if name=='middle':
            p.cmd('script-message-to','viewer_recovery','seek-percent','58','exact')
            p.wait(lambda:abs(p.prop('time-pos')-5.8)<.06);p.cmd('set_property','pause',False)
            p.wait(lambda:p.prop('time-pos')>6.3);p.cmd('set_property','pause',True)
            p.wait(lambda:not p.prop('user-data/viewer/recovery-state')['gap'])
            p.cmd('screenshot-to-file',str(out/'regression/resumed.png'),'window')
            rgb=Image.open(out/'regression/resumed.png').convert('RGB')
            center=rgb.crop((rgb.width//4,rgb.height//4,rgb.width*3//4,rgb.height*3//4))
            assert sum(max(v)-min(v)>40 for v in center.getdata())>1000,'Valid picture failed to resume'
    # File-local recovery state must not alter clean playback or leave filters behind.
    p.cmd('loadfile',str(ROOT/'portable_config/cache/player-controls/video.mp4'))
    p.wait(lambda:(p.prop('user-data/viewer/decode-health') or {}).get('source','').endswith('video.mp4'))
    assert not any(f.get('label')=='viewer-recovery-clock' for f in p.prop('vf'))
    assert p.prop('hr-seek-framedrop')==True
    assert 'Lua error' not in (out/'regression/player.log').read_text(encoding='utf-8',errors='replace')
(out/'regression/report.json').write_text(json.dumps(report,indent=2),encoding='utf-8')
print('PASS middle/leading/trailing gaps, no audio, audio gaps, exact seeks, continuous clock, pause and valid-frame resumption')
