"""Shared wheel zoom reaches 20 ms, refines real data, and returns to 30 s."""
import json,time
from PIL import Image
from player_session import Player,ROOT

out=ROOT/'portable_config/cache/spectrum-micro-zoom'
reports=[];shots=[]
with Player(out) as p:
    p.cmd('set_property','user-data/viewer/debug-info',True)
    for kind,filename in [('audio','detail.wav'),('video','detail.mkv')]:
        p.cmd('loadfile',str(ROOT/'portable_config/cache/spectrum-resolution'/filename))
        p.wait(lambda:p.prop('user-data/viewer/mode')==kind)
        time.sleep(.3);p.cmd('seek',4,'absolute+exact')
        p.cmd('script-message-to','viewer_audio' if kind=='audio' else 'viewer_ui','toggle-info')
        def status():
            return ((p.prop('user-data/viewer/audio-layout') or {}).get('spectrum_window') if kind=='audio'
                    else p.prop('user-data/viewer/video-spectrum-status')) or {}
        def bounds():
            return (p.prop('user-data/viewer/audio-layout')['spectrum_bounds'] if kind=='audio'
                    else p.prop('user-data/viewer/video-spectrum'))
        p.wait(lambda:status().get('duration')==30)
        if kind=='audio':
            p.wait(lambda:(p.prop('user-data/viewer/audio-layout') or {}).get('progress')==1)
        def wheel(n,count):
            for _ in range(count):
                if kind=='audio':
                    b=bounds();p.cmd('mouse',int(b['x']+b['w']/2),int(b['y']+b['h']/2))
                p.cmd('script-message-to','viewer_audio' if kind=='audio' else 'viewer_video_spectrum','wheel',str(n))
        wheel(1,32)
        p.wait(lambda:status().get('duration')==.02)
        p.wait(lambda:status().get('ready',0)>0 and status().get('refining') is False,25)
        fine=status();assert fine['errors']==0,fine
        assert fine['target_step']<=max(1/48000,.02/fine['pixel_width']),fine
        wheel(1,3);time.sleep(.1);assert status()['duration']==.02
        path=out/(kind+'.png');p.cmd('screenshot-to-file',str(path),'window')
        b=bounds();im=Image.open(path)
        crop=im.crop((int(b['x'])-2,int(b.get('header_y',b['y']-40))-4,int(b['x']+b['w'])+2,int(b['y']+b['h'])+4))
        shots.append(crop)
        wheel(-1,32);p.wait(lambda:status().get('duration')==30)
        reports.append({'kind':kind,'fine':fine,'restored_duration':status()['duration']})
    assert 'Lua error' not in (out/'player.log').read_text(encoding='utf-8',errors='replace')
sheet=Image.new('RGB',(max(im.width for im in shots),sum(im.height for im in shots)))
y=0
for im in shots:sheet.paste(im,(0,y));y+=im.height
sheet.save(out/'charts.png')
(out/'report.json').write_text(json.dumps(reports,indent=2),encoding='utf-8')
print('PASS audio/video +/-0.01 s, real sample refinement, clamp and zoom back to +/-15 s')
