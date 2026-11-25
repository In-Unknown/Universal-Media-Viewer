"""Window-level revisit oracle for a user-supplied Illustrator image and its real neighbor."""
import argparse
import time
from pathlib import Path

import numpy as np
from tempfile import TemporaryDirectory

from player_session import Player, ROOT
from window_capture import window, capture_client


parser = argparse.ArgumentParser()
parser.add_argument('source', type=Path)
parser.add_argument('--zoom', type=int, default=0)
args = parser.parse_args()
source = args.source.resolve()
with TemporaryDirectory() as temp, Player(Path(temp) / 'player', isolate_input=True, geometry='1100x800+20+20',
            extra_args=['--target-trc=srgb', '--autocreate-playlist=same', str(source)]) as player:
    player.wait(lambda: (player.prop('user-data/viewer/image-stream-status') or {}).get('phase') == 'viewport', 30)
    hwnd = player.wait(lambda: window(player.proc.pid))
    for _ in range(args.zoom):
        player.cmd('script-message-to', 'viewer_ui', 'zoom-center', '1')
    if args.zoom:
        time.sleep(.5)
    time.sleep(.2)
    before = np.asarray(capture_client(hwnd)).copy()
    initial_connections = player.prop('user-data/viewer/image-stream-status')['connections']
    playlist = player.prop('playlist') or []
    pos = player.prop('playlist-pos')
    assert pos + 1 < len(playlist), (pos, len(playlist))
    next_path = playlist[pos + 1]['filename']
    player.cmd('playlist-next', 'force')
    player.wait(lambda: (player.prop('user-data/viewer/metadata') or {}).get('path') == next_path, 20)
    time.sleep(2)
    player.cmd('playlist-prev', 'force')
    player.wait(lambda: (player.prop('user-data/viewer/metadata') or {}).get('path') == str(source), 20)
    player.wait(lambda: (player.prop('user-data/viewer/image-stream-status') or {}).get('connections', 0) > initial_connections, 20)
    d = player.prop('osd-dimensions')
    top = round(d['h'] * player.prop('video-margin-ratio-top'))
    bottom = round(d['h'] * player.prop('video-margin-ratio-bottom'))
    crop = (slice(top + 20, d['h'] - bottom - 20), slice(20, d['w'] - 20), slice(0, 3))
    reference = before[crop].astype(int)
    def error():
        return int(np.abs(np.asarray(capture_client(hwnd))[crop].astype(int) - reference).max())
    player.wait(lambda: error() <= 3)
    maximum = 0
    until = time.monotonic() + 2
    while time.monotonic() < until:
        maximum = max(maximum, error())
        time.sleep(.02)
    assert maximum <= 3, maximum
    print('Two-second neighbor dwell and two-second return observation passed. Maximum RGB error:', maximum)
