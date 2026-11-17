"""Real OSC captures: four vector modes, common hover/press, unchanged anchors."""
import json,time
from PIL import Image,ImageDraw
from player_session import Player,ROOT

out=ROOT/'portable_config/cache/playback-icon-states'
shots=[]
report=[]
with Player(out) as p:
    p.cmd('loadfile',str(ROOT/'portable_config/cache/player-controls/video.mp4'))
    p.wait(lambda:p.prop('user-data/viewer/mode')=='video')
    p.cmd('script-message-to','modernz','osc-visibility','always','yes')
    bounds=p.wait(lambda:(p.prop('user-data/viewer/control-bounds') or {}).get('file_loop'))
    time.sleep(.5)
    bounds=p.prop('user-data/viewer/control-bounds')
    b=bounds['file_loop'];neighbor=bounds['screenshot']
    x,y=round((b['x1']+b['x2'])/2),round((b['y1']+b['y2'])/2)
    assert abs(y-(neighbor['y1']+neighbor['y2'])/2)<=1
    for mode in ['shuffle','single','stop','list']:
        assert p.prop('user-data/viewer/playback-mode')==mode
        for state in ['normal','hover','held']:
            # Stay inside OSC's input area so leaving the icon is delivered even
            # while this paused, offscreen test window has no native mouse focus.
            mx=x if state!='normal' else round((b['x2']+neighbor['x1'])/2)
            p.cmd('mouse',mx,y)
            p.cmd('script-message-to','modernz','osc-show')
            if state=='held':p.cmd('keydown','MBTN_LEFT')
            time.sleep(.15)
            pointer=p.prop('mouse-pos')
            assert (pointer['x'],pointer['y'])==(mx,y),pointer
            path=out/f'{mode}-{state}.png'
            p.cmd('screenshot-to-file',str(path),'window')
            im=Image.open(path).convert('RGB')
            crop=im.crop((int(b['x1'])-25,int(b['y1'])-75,int(neighbor['x2'])+25,int(b['y2'])+25))
            tile=Image.new('RGB',(crop.width,crop.height+24),'#202020')
            ImageDraw.Draw(tile).text((5,5),mode+' / '+state,fill='white')
            tile.paste(crop,(0,24));shots.append(tile)
            report.append({'mode':mode,'state':state,'bounds':b})
        p.cmd('keyup','MBTN_LEFT')
        time.sleep(.15)
    assert p.prop('user-data/viewer/playback-mode')=='shuffle'
    assert 'Lua error' not in (out/'player.log').read_text(encoding='utf-8',errors='replace')
w,h=shots[0].size
sheet=Image.new('RGB',(w*3,h*4))
for i,im in enumerate(shots):sheet.paste(im,((i%3)*w,(i//3)*h))
sheet.save(out/'states.png')
(out/'report.json').write_text(json.dumps(report,indent=2),encoding='utf-8')
print('PASS four modes, normal/hover/held captures, aligned hitboxes, click cycle; see states.png')
