"""Item 04: real wheel routing, bounded span, and fixed spectrum placement."""
import json, time, subprocess
from player_session import Player, ROOT

out=ROOT/'portable_config/cache/audio-spectrum-test'
out.mkdir(parents=True,exist_ok=True)
records=[]
for seconds in [36,4]:
    media=out/f'tone-{seconds}.mp3'
    subprocess.run(['ffmpeg','-v','error','-y','-f','lavfi','-i',f'sine=duration={seconds}','-c:a','libmp3lame',str(media)],check=True,timeout=15)
    with Player(out/str(seconds)) as p:
        p.cmd('loadfile',str(media))
        p.wait(lambda:(p.prop('user-data/viewer/audio-layout') or {}).get('buttons'))
        p.cmd('script-message-to','viewer_audio','toggle-info')
        p.wait(lambda:(p.prop('user-data/viewer/audio-layout') or {}).get('progress')==1)
        def wheel(key):
            layout=p.prop('user-data/viewer/audio-layout');b=layout['spectrum_bounds']
            x,y=int(b['x']+b['w']/2),int(b['y']+b['h']/2)
            before=layout['spectrum_window']['duration']
            expected=max(2,before-2) if key=='WHEEL_UP' else min(max(30,p.prop('duration')),before+2)
            for attempt in range(12):
                p.cmd('mouse',x,y);pointer=p.prop('mouse-pos')
                if (pointer['x'],pointer['y'])!=(x,y):
                    time.sleep(.03);continue # Live desktop input replaced the synthetic point.
                p.cmd('keypress',key)
                try:
                    p.wait(lambda:abs(p.prop('user-data/viewer/audio-layout')['spectrum_window']['duration']-expected)<.01,.25)
                    return
                except AssertionError:
                    after=p.prop('mouse-pos')
                    if (after['x'],after['y'])==(x,y):
                        raise AssertionError({'requested':[x,y],'before':before,'expected':expected,'after':p.prop('user-data/viewer/audio-layout')['spectrum_window']})
            raise AssertionError('Live mouse input repeatedly displaced this isolated test pointer')
        for _ in range(3):
            wheel('WHEEL_UP');wheel('WHEEL_DOWN')
        for _ in range(18):wheel('WHEEL_UP')
        assert p.prop('user-data/viewer/audio-layout')['spectrum_window']['duration']==2
        for _ in range(22):wheel('WHEEL_DOWN')
        data=p.prop('user-data/viewer/audio-layout')
        assert abs(data['spectrum_window']['duration']-max(30,p.prop('duration')))<.01
        bounds=data['spectrum_bounds'];body=next(b for b in data['buttons'] if b['name']=='info-body')
        p.cmd('mouse',int(body['x']+body['w']/2),int(body['y']+body['h']/2))
        p.cmd('keypress','WHEEL_DOWN');time.sleep(.15)
        assert p.prop('user-data/viewer/audio-layout')['spectrum_bounds']==bounds
        records.append({'duration':p.prop('duration'),'max_span':data['spectrum_window']['duration']/2,'fixed_bounds':bounds})
        p.cmd('screenshot-to-file',str(out/f'spectrum-{seconds}.png'),'window')
(out/'report.json').write_text(json.dumps(records,indent=2),encoding='utf-8')
print('PASS audio spectrum: alternating wheel, 1-second minimum, duration-dependent maximum, fixed bounds',flush=True)
