"""Compare presented native photo pixels before and after a tiled-image visit."""
import json
import subprocess
import time

import numpy as np
from PIL import Image, ImageDraw
from player_session import Player, ROOT
from window_capture import window, capture_client

out = ROOT / 'portable_config/cache/runtime/handoff-color'
out.mkdir(parents=True, exist_ok=True)
ffmpeg = ROOT / 'portable_config/windows/ffmpeg/bin/ffmpeg.exe'
subprocess.run([str(ffmpeg), '-v', 'error', '-f', 'lavfi', '-i', 'color=s=16x16',
                '-vf', 'format=rgb24,iccgen=color_primaries=smpte432:color_trc=linear',
                '-frames:v', '1', '-y', str(out / 'profile.png')], check=True)
icc = Image.open(out / 'profile.png').info['icc_profile']
photo = Image.new('RGB', (320, 200), (70, 95, 120))
ImageDraw.Draw(photo).rectangle((140, 80, 180, 120), fill=(175, 85, 60))
photo.save(out / 'plain.jpg', quality=98, subsampling=0)
scan = (out / 'plain.jpg').read_bytes()
segment = b'ICC_PROFILE\0\x01\x01' + icc
(out / 'p3.jpg').write_bytes(scan[:2] + b'\xff\xe2' + (len(segment)+2).to_bytes(2, 'big') + segment + scan[2:])
photo.save(out / 'plain.png')
photo.save(out / 'packet.tif')
photo.putalpha(128)
photo.save(out / 'alpha.png')
photo.save(out / 'alpha-p3.png', icc_profile=icc)
report = []
for name in ('plain.jpg', 'p3.jpg', 'plain.png', 'alpha.png', 'alpha-p3.png'):
    path = out / name
    playlist = out / (name + '.m3u')
    playlist.write_text(str(path) + '\n' + str(out / 'packet.tif'), encoding='utf8')
    with Player(out / (name + '-player'), geometry='900x700+20+20', isolate_input=True,
                extra_args=['--gpu-api=d3d11', '--target-trc=srgb', '--target-prim=bt.709',
                            '--icc-profile-auto=no', '--dither-depth=no', str(playlist)]) as p:
        p.wait(lambda: (p.prop('user-data/viewer/metadata') or {}).get('path') == str(path))
        hwnd = p.wait(lambda: window(p.proc.pid))
        p.cmd('script-message-to', 'viewer_ui', 'actual-size')
        time.sleep(.4)

        def capture():
            frame = np.asarray(capture_client(hwnd))[:, :, :3].astype(int)
            d = p.prop('osd-dimensions')
            top = round(d['h'] * p.prop('video-margin-ratio-top'))
            bottom = round(d['h'] * p.prop('video-margin-ratio-bottom'))
            return frame[top+12:d['h']-bottom-12, 12:d['w']-12]

        before = capture()
        p.cmd('playlist-next', 'force')
        p.wait(lambda: (p.prop('user-data/viewer/image-stream-status') or {}).get('phase') == 'viewport', 30)
        time.sleep(.3)
        shader = p.prop('user-data/viewer/image-stream')['shader']
        p.cmd('playlist-prev', 'force')
        p.wait(lambda: (p.prop('user-data/viewer/metadata') or {}).get('path') == str(path))
        time.sleep(.4)
        assert shader in p.prop('glsl-shaders'), 'Test did not exercise retained hybrid'
        after = capture()
        error = int(np.abs(before-after).max())
        Image.fromarray(before.astype('uint8')).save(out / (name + '-before.png'))
        Image.fromarray(after.astype('uint8')).save(out / (name + '-after.png'))
        assert error <= 1, (name, 'Native pixels changed after tile handoff', error)
        report.append({'file': name, 'max_error': error, 'canvas': after[0, 0].tolist()})
        log = (out / (name + '-player') / 'player.log').read_text(encoding='utf8', errors='replace')
        assert 'Lua error' not in log and 'Failed executing hook' not in log
(out / 'report.json').write_text(json.dumps(report, indent=2), encoding='utf8')
print(json.dumps(report))
