"""Synthetic actual-window pixels: overflow must meet the rounded card bottom."""
import json
import time
from pathlib import Path
import numpy as np
from player_session import Player, ROOT
from window_capture import window, capture_client

out=ROOT/'portable_config/cache/runtime/playlist-bottom-edge'
out.mkdir(parents=True,exist_ok=True)
fixture=ROOT/'portable_config/cache/runtime/ui-scrolling/tone.wav'
assert fixture.exists(), 'Generate ui-scrolling synthetic fixtures first'
playlist=out/'list.m3u'
playlist.write_text('\n'.join([str(fixture)]*60),encoding='utf8')
key='user-data/viewer/audio-layout'
report=[]
for width,height in [(1100,800),(1000,700)]:
    with Player(out/str(width),geometry=f'{width}x{height}+20+20',isolate_input=True,
                extra_args=['--mute=yes','--hidpi-window-scale=no',
                            '--playlist='+str(playlist),'--playlist-start=30']) as p:
        p.wait(lambda:(p.prop(key) or {}).get('queue')==60)
        p.cmd('script-message-to','viewer_audio','toggle-playlist');time.sleep(.6)
        st=p.prop(key);clip=st['playlist_clip'];pane=st['pane'];scale=p.prop('display-hidpi-scale') or 1
        assert abs(clip['y']+clip['h']-pane['y']-pane['h'])<.01, 'fixed bottom gap'
        p.cmd('mouse',round(clip['x']+clip['w']/2),round(clip['y']+clip['h']/2))
        p.cmd('script-message-to','viewer_audio','wheel','-20');time.sleep(.35)
        st=p.prop(key)
        # An empty horizontal area avoids all synthetic labels and artwork.
        x=round(pane['x']+pane['w']*.72);bottom=round(pane['y']+pane['h'])
        def pixels():
            time.sleep(.35)
            return np.asarray(capture_client(window(p.proc.pid))).astype(float)
        middle=pixels()
        top=round(clip['y'])+3
        left=round(pane['x'])+2;right=round(pane['x']+pane['w'])-3
        side_values=[middle[top,left].mean(),middle[top,right].mean()]
        assert max(side_values)<225 and abs(side_values[0]-side_values[1])<3, ('top shadow leaves side gutters',side_values,st['scroll'])
        near=middle[bottom-4:bottom-2,x-3:x+3].mean()
        interior=middle[bottom-round(32*scale):bottom-round(28*scale),x-3:x+3].mean()
        assert near<interior-8, 'overflow shadow stops above bottom edge'
        # The gutter is wider than the card radius: no content/shadow may fill
        # the exterior bottom corner. The center must remain inside the card.
        corner=middle[bottom-2,round(pane['x'])+1].mean()
        assert corner<near-20, 'rounded corner was filled by scrolling layer'
        p.cmd('script-message-to','viewer_audio','wheel','-100000');time.sleep(.4)
        end=p.prop(key)
        assert abs(end['scroll']-end['scroll_max'])<.01
        final=pixels();at_end=final[bottom-4:bottom-2,x-3:x+3].mean()
        assert at_end>near+8, 'bottom shadow persisted at end'
        report.append(dict(width=width,scale=scale,bottom_gap=0,top_sides=side_values,overflow_rgb=round(near,2),
                           end_rgb=round(at_end,2),corner_rgb=round(corner,2)))
(out/'report.json').write_text(json.dumps(report),encoding='utf8')
print(json.dumps(report))
