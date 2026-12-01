"""Check the audio speed floor using native wheel messages over the footer button."""
import argparse
import ctypes as c
from ctypes import wintypes as w
import math
from pathlib import Path
import tempfile
import time
import wave

from player_session import Player, ROOT
from window_capture import u, window


def check_rate(folder, rate, executable, config):
    media = folder / f'{rate}.wav'
    with wave.open(str(media), 'wb') as wav:
        wav.setparams((1, 2, rate, 0, 'NONE', ''))
        wav.writeframes(bytes(rate * 2 * 12))
    with Player(folder, geometry='950x600+80+80', executable=executable,
                extra_args=['--config-dir=' + str(config), '--ao=null', str(media)]) as player:
        def layout():
            return player.prop('user-data/viewer/audio-layout') or {}

        player.wait(lambda: layout().get('speed_label') and player.prop('viewer-audio-source-rate') == rate)
        player.cmd('set_property', 'user-data/viewer/debug-info', True)
        hwnd = player.wait(lambda: window(player.proc.pid))
        def notch(delta, expected):
            # The startup window can still resize after the audio scene first appears.
            label = layout()['speed_label']
            x, y = round(label['x'] + label['width']/2 - 2), round(label['y'])
            point = w.POINT(x, y)
            assert u.ClientToScreen(hwnd, c.byref(point))
            player.cmd('mouse', x, y)
            player.wait(lambda: player.prop('mouse-pos')['x'] == x and player.prop('mouse-pos')['y'] == y)
            assert u.PostMessageW(hwnd, 0x20A, (delta & 0xffff) << 16,
                                  ((point.y & 0xffff) << 16) | (point.x & 0xffff))
            # mpv's IPC JSON has six decimal places. Even adjacent fine marks are > .002 apart.
            try:
                player.wait(lambda: math.isclose(player.prop('speed'), expected, abs_tol=5.1e-7), 3)
            except AssertionError as error:
                raise AssertionError((delta,expected,player.prop('speed'),player.prop('mouse-pos'),
                                      layout().get('hover'),layout().get('speed_label'))) from error

        time.sleep(.4)
        for expected in (.75, .5, .25):
            notch(-120, expected)
        minimum = 1 / rate
        for n in range(1, 121):
            notch(-120, .25 + (minimum - .25)*n/120)
        notch(-120, minimum)
        player.cmd('set_property', 'pause', False)
        t0 = player.wait(lambda: player.prop('audio-pts'))
        player.wait(lambda: (player.prop('audio-pts') or 0) > t0)
        player.cmd('set_property', 'pause', True)
        for n in range(1, 121):
            notch(120, minimum + (.25 - minimum)*n/120)
        notch(120, .5)
        def notices():
            return player.prop('user-data/viewer/toasts') or []

        key = 'playback-speed'
        player.wait(lambda: any(n['id']==key and n['text'].endswith('0.5×') for n in notices()))
        player.cmd('script-message-to','viewer_feedback','toast','Marker','persistent','marker')
        player.wait(lambda: any(n['id']=='marker' for n in notices()))
        time.sleep(1.1)
        notch(120,.75)
        player.wait(lambda: any(n['id']==key and n['text'].endswith('0.75×') for n in notices()))
        time.sleep(1.3)
        rows=notices()
        assert [n['id'] for n in rows if n['id'] in (key,'marker')]==[key,'marker']
        assert len([n for n in rows if n['text'].startswith('播放速度')])==1
        player.wait(lambda: all(n['id']!=key for n in notices()),2)
        assert any(n['id']=='marker' for n in notices())
        print(f'{rate} Hz: 120 equal steps each way, clock advances, one speed row updates and expires', flush=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--executable', type=Path, default=ROOT / 'build/runtime/umv.exe')
    parser.add_argument('--config', type=Path, default=ROOT / 'portable_config')
    args = parser.parse_args()
    u.PostMessageW.argtypes = [w.HWND, w.UINT, w.WPARAM, w.LPARAM]
    with tempfile.TemporaryDirectory(prefix='umv-audio-wheel-') as directory:
        for rate in (44100, 48000):
            check_rate(Path(directory), rate, args.executable.resolve(), args.config.resolve())
