"""Isolate the menu blur from foreground and shadow on a high-frequency canvas."""
import time

import numpy as np
from PIL import Image

from player_session import Player, ROOT
from window_capture import capture_client, window

out = ROOT / 'portable_config/cache/menu-glass-alignment'
out.mkdir(parents=True, exist_ok=True)
y, x = np.indices((800, 1280))
checker = ((x // 5 + y // 5) % 2).astype(np.uint8) * 145
media = out / 'checker.png'
Image.fromarray(checker[:, :, None] + np.uint8([45, 55, 65])).save(media)
script = out / 'glass_probe.lua'
script.write_text("""
local glass=assert(loadfile(mp.find_config_file('script-modules/viewer-menu-glass.lua')))()
mp.register_script_message('probe',function()
    glass.show({{x=480,y=340,w=160,h=100,s=1}},mp.get_property_native('osd-dimensions'))
end)
mp.register_script_message('reset',glass.hide)
""", encoding='utf-8')

with Player(out/'player', geometry='1200x800+0+0', extra_args=[
        '--script='+str(script), str(media)]) as player:
    player.wait(lambda: player.prop('user-data/viewer/mode') == 'image')
    hwnd = player.wait(lambda: window(player.proc.pid))
    for angle in (0, 90, 180, 270):
        player.cmd('set', 'video-rotate', str(angle))
        time.sleep(.6)
        original = np.asarray(capture_client(hwnd), dtype=np.int16)
        player.cmd('script-message-to', 'glass_probe', 'probe')
        time.sleep(.25)
        blurred = np.asarray(capture_client(hwnd), dtype=np.int16)
        changed = np.abs(blurred-original).max(axis=2) > 8
        inside = changed[340:440, 480:640].sum()
        outside = changed.sum()-inside
        assert inside > 14400 and outside == 0, (angle, inside, outside)
        print(f'{angle} degrees: {inside} changed inside, {outside} outside')
        player.cmd('script-message-to', 'glass_probe', 'reset')
        time.sleep(.2)
