"""Open real built-in audio selectors through the localized console."""
import time
from player_session import Player,ROOT

out=ROOT/'portable_config/cache/audio-selector-language'
with Player(out) as p:
    p.cmd('loadfile',str(ROOT/'portable_config/cache/player-controls/video.mp4'))
    p.wait(lambda:p.prop('user-data/viewer/mode')=='video')
    for binding,name in [('select-aid','track'),('select-audio-device','device')]:
        p.cmd('script-binding','select/'+binding)
        p.wait(lambda:p.prop('user-data/mpv/console/open'))
        time.sleep(.3)
        p.cmd('screenshot-to-file',str(out/(name+'.png')),'window')
        p.cmd('script-message-to','console','disable')
        p.wait(lambda:not p.prop('user-data/mpv/console/open'))
print('Audio selector captures ready')
