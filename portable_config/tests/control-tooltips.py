"""Capture a single mode's real hover feedback for visual review."""
import sys,time,json
from PIL import Image
from player_session import Player,ROOT
mode=sys.argv[1];assert mode in ['audio','video']
out=ROOT/'portable_config/cache/control-tooltips'/mode
media=ROOT/'portable_config/cache/player-controls'/('tone.mp3' if mode=='audio' else 'video.mp4')
shots=[]
with Player(out) as p:
    p.cmd('loadfile',str(media));p.wait(lambda:p.prop('user-data/viewer/mode')==mode)
    if mode=='video':p.cmd('script-message-to','modernz','osc-visibility','always','yes')
    time.sleep(.5)
    for name,speed in [('play',1),('speed',2)]:
        p.cmd('set_property','speed',speed);time.sleep(.15)
        if mode=='audio':
            b=next(b for b in p.prop('user-data/viewer/audio-layout')['buttons'] if b['name']==name)
            x,y=b['x']+b['w']/2,b['y']+b['h']/2
        else:
            b=p.prop('user-data/viewer/control-bounds')['play_pause' if name=='play' else name]
            x,y=(b['x1']+b['x2'])/2,(b['y1']+b['y2'])/2
        for attempt in range(8):
            p.cmd('mouse',int(x),int(y))
            if mode=='video':p.cmd('script-message-to','modernz','osc-show')
            time.sleep(.1)
            pointer=p.prop('mouse-pos')
            if (pointer['x'],pointer['y'])!=(int(x),int(y)):continue
            p.cmd('screenshot-to-file',str(out/f'{name}.png'),'window')
            pointer=p.prop('mouse-pos')
            if (pointer['x'],pointer['y'])==(int(x),int(y)):break
        else:raise AssertionError('Live mouse displaced tooltip probe')
        im=Image.open(out/f'{name}.png');shots.append(im.crop((max(0,int(x)-230),max(0,int(y)-220),min(im.width,int(x)+230),min(im.height,int(y)+65))))
    sheet=Image.new('RGB',(sum(im.width for im in shots),max(im.height for im in shots)));x=0
    for im in shots:sheet.paste(im,(x,0));x+=im.width
    sheet.save(out/'tooltips.png')
    assert 'Lua error' not in (out/'player.log').read_text(encoding='utf-8',errors='replace')
print(mode,'tooltip screenshots ready')
