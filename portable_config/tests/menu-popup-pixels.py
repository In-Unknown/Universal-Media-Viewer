"""Compare presented menu pixels on synthetic media. Run on an unobstructed Windows desktop."""
import ctypes
import subprocess
import time
from ctypes import wintypes

import numpy as np
from PIL import Image, ImageGrab

from player_session import Player, ROOT
from window_capture import u, window

BASELINE = '30c62a5ebe33d8338c405d76052ca218441c4e2d'
OUT = ROOT / 'portable_config/cache/menu-popup-pixels'


def fixtures():
    y, x = np.indices((800, 1280))
    bright = ((x // 5 + y // 5) % 2).astype(np.uint8) * 145
    image = OUT / 'checker.png'
    Image.fromarray(bright[:, :, None] + np.uint8([45, 55, 65])).save(image)
    yield 'image', image
    for mode, source, filename in [('audio', 'sine=duration=3', 'tone.wav'),
                                   ('video', 'testsrc2=size=640x360:duration=2', 'pattern.mp4')]:
        path = OUT / filename
        subprocess.run(['ffmpeg', '-loglevel', 'error', '-y', '-f', 'lavfi', '-i', source,
                        '-threads', '1', str(path)], check=True)
        yield mode, path


def snapshot(player, hwnd, script):
    at = wintypes.POINT(20, 16)
    u.ClientToScreen(hwnd, ctypes.byref(at))
    u.SetCursorPos(at.x, at.y)
    player.cmd('mouse', 20, 16)
    time.sleep(.1)  # Deliver the move before opening either menu.
    player.cmd('script-message-to', script, 'toggle')
    try:
        layout = player.wait(lambda: (player.prop('user-data/viewer/context-menu-layout') or {}).get('panels'))[0]
        origin = wintypes.POINT(0, 0)
        u.ClientToScreen(hwnd, ctypes.byref(origin))
        x, y, w, h = (int(layout[k]) for k in ('x', 'y', 'w', 'h'))
        box = (origin.x+x, origin.y+y, origin.x+x+w, origin.y+y+h)
        time.sleep(.4)
        # A nonactivating popup can be visible while another app holds keyboard focus.
        u.WindowFromPoint.argtypes = [wintypes.POINT]
        u.WindowFromPoint.restype = wintypes.HWND
        for dx, dy in ((12, 12), (w-12, 12), (w//2, h//2), (12, h-12), (w-12, h-12)):
            covered = u.WindowFromPoint(wintypes.POINT(box[0]+dx, box[1]+dy))
            pid = wintypes.DWORD()
            u.GetWindowThreadProcessId(covered, ctypes.byref(pid))
            assert pid.value == player.proc.pid, 'test panel obscured'
        pixels = ImageGrab.grab(bbox=box, include_layered_windows=True).convert('RGB')
        return box, np.asarray(pixels, dtype=np.int16)
    finally:
        player.cmd('script-message-to', script, 'close')
        player.wait(lambda: not player.prop('user-data/viewer/context-menu-open'))
        time.sleep(.3)


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    reference = OUT / 'reference_menu.lua'
    reference.write_bytes(subprocess.check_output(
        ['git', 'show', BASELINE + ':portable_config/scripts/viewer-menu.lua'], cwd=ROOT))
    passed = True
    for mode, media in fixtures():
        with Player(OUT/mode, geometry='1600x900+0+0', extra_args=[
                '--script='+str(reference), str(media)]) as player:
            player.wait(lambda: player.prop('user-data/viewer/mode') == mode)
            player.cmd('set', 'pause', 'yes')
            hwnd = player.wait(lambda: window(player.proc.pid))
            u.SetForegroundWindow(hwnd)
            time.sleep(1)
            box, original = snapshot(player, hwnd, 'reference_menu')
            for script in ('reference_menu', 'viewer_menu'):
                current_box, current = snapshot(player, hwnd, script)
                assert current_box == box, (mode, script, box, current_box)
                diff = np.abs(current-original)
                changed = np.count_nonzero(diff.max(axis=2))
                print(f'{mode} {script}   changed={changed}   max={diff.max()}   mean={diff.mean():.4f}')
                passed &= changed == 0
    return 0 if passed else 1


if __name__ == '__main__':
    raise SystemExit(main())
