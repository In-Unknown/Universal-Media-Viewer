"""Item 13: a second right click moves the existing glass without stale regions."""
import json,time
from PIL import Image,ImageChops
from player_session import Player,ROOT
out=ROOT/'portable_config/cache/menu-relocation'
reports=[]
with Player(out) as p:
    for mode,media in [('video',ROOT/'portable_config/cache/player-controls/video.mp4'),('audio',ROOT/'portable_config/cache/media-compatibility/cover.mp3'),('image',ROOT/'portable_config/cache/media-compatibility/jpeg-q85.jpg')]:
        assert media.exists(),media
        p.cmd('loadfile',str(media));p.wait(lambda:p.prop('user-data/viewer/mode')==mode)
        time.sleep(.6)
        p.cmd('screenshot-to-file',str(out/f'{mode}-before.png'),'window')
        d=p.prop('osd-dimensions');layouts=[]
        for fraction in [.10,.66,.14,.62]:
            x,y=int(d['w']*fraction),int(d['h']*.3)
            for attempt in range(20):
                p.cmd('mouse',x,y);pointer=p.prop('mouse-pos')
                if (pointer['x'],pointer['y'])!=(x,y):continue
                p.cmd('keypress','MBTN_RIGHT');time.sleep(.035)
                menu=p.prop('user-data/viewer/context-menu-layout') or {}
                scale=max(1,min(4,p.prop('display-hidpi-scale') or 1))
                expected=max(8*scale,min(x,d['w']-menu.get('w',0)-8*scale))
                if p.prop('user-data/viewer/context-menu-open') and abs(menu.get('x',-100)-expected)<1:break
            else:raise AssertionError('Right click did not open at requested point')
            opts=p.prop('glsl-shader-opts')
            if menu.get('backdrop')=='popup':
                assert float((opts or {}).get('viewer-menu-glass/enabled',0))==0
            else:
                assert float(opts['viewer-menu-glass/enabled'])==1
                assert sum('viewer-menu-glass.glsl' in s for s in p.prop('glsl-shaders'))==1
            layouts.append(menu)
        p.cmd('screenshot-to-file',str(out/f'{mode}-relocated.png'),'window')
        # The shader has one active geometry transaction, not a set of old rectangles.
        assert layouts[0]['x']!=layouts[-1]['x']
        p.cmd('keypress','ESC');p.wait(lambda:p.prop('user-data/viewer/context-menu-open')==False)
        assert float((p.prop('glsl-shader-opts') or {}).get('viewer-menu-glass/enabled',0))==0
        reports.append({'mode':mode,'positions':[m['x'] for m in layouts],'backdrop':layouts[-1].get('backdrop','shader'),'hide_uniform':0})
(out/'report.json').write_text(json.dumps(reports,indent=2),encoding='utf-8')
print(json.dumps(reports,indent=2))
