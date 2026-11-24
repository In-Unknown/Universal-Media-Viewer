"""Windows SDR presented-pixel regression. Requires Pillow, numpy and FFmpeg with iccgen."""
import argparse
from pathlib import Path
import subprocess
import time

import numpy as np
from PIL import Image, ImageDraw

from player_session import Player
from window_capture import window, capture

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--output', type=Path, required=True)
parser.add_argument('--gpu-api', choices=('opengl', 'd3d11'), default='opengl')
parser.add_argument('--baseline', type=Path, help='Optional pre-fix viewer-image-transform.glsl')
args = parser.parse_args()
out = args.output.resolve()
out.mkdir(parents=True, exist_ok=True)
subprocess.run(['ffmpeg', '-v', 'error', '-f', 'lavfi', '-i', 'color=s=16x16',
                '-vf', 'format=rgb24,iccgen=color_primaries=smpte432:color_trc=linear',
                '-frames:v', '1', '-y', str(out / 'profile.png')], check=True)
icc = Image.open(out / 'profile.png').info['icc_profile']
fixture = Image.new('RGB', (320, 200), (70, 95, 120))
ImageDraw.Draw(fixture).rectangle((140, 80, 180, 120), fill=(175, 85, 60))
plain = out / 'plain.jpg'
fixture.save(plain, quality=98, subsampling=0)
# Insert one ICC APP2 segment after SOI; preserve every byte of the scan.
segment = b'ICC_PROFILE\0\x01\x01' + icc
jpeg = plain.read_bytes()
tagged = out / 'p3.jpg'
tagged.write_bytes(jpeg[:2] + b'\xff\xe2' + (len(segment)+2).to_bytes(2, 'big') + segment + jpeg[2:])
alpha = out / 'alpha.png'
fixture.putalpha(128)
fixture.save(alpha)
alpha_tagged = out / 'alpha-p3.png'
fixture.save(alpha_tagged, icc_profile=icc)

refs = []
for path in (plain, tagged, alpha, alpha_tagged):
    with Player(out / path.stem, isolate_input=True, geometry='640x480+20+20', extra_args=[
            '--load-scripts=no', '--script=' + str(Path(__file__).with_name('image-zoom-probe.lua')),
            '--gpu-api=' + args.gpu_api, '--target-trc=srgb', '--target-prim=bt.709',
            '--target-peak=203', '--icc-profile-auto=no',
            '--dither-depth=no', '--osd-level=0', str(path)]) as p:
        p.wait(lambda: p.prop('video-out-params'))
        hwnd = p.wait(lambda: window(p.proc.pid))

        def msg(*args):
            p.cmd('script-message-to', 'image_zoom_probe', *map(str, args))
            time.sleep(.08)

        def frame(label):
            im = capture(hwnd)
            im.save(out / f'{path.stem}-{label}.png')
            return np.asarray(im, dtype=int)

        msg('init', 'native')
        ref = frame('native')
        height, width = ref.shape[:2]
        bg = ref[8, width//2]
        middle = ref[height//2, width//2]
        outer = ref[height//2, width//2-64]
        assert np.max(abs(outer-bg)) > 15, (bg, outer)
        if args.gpu_api == 'opengl':
            assert np.all(bg == 32), ('reference SDR canvas', bg)
        refs.append(middle)
        msg('init', 'shader')
        msg('wheel', -.8, width//2, height//2)
        msg('step', .3)
        msg('drag', 23, -11)
        shaders = p.prop('glsl-shaders')
        if args.baseline and path != alpha:
            p.cmd('set_property', 'glsl-shaders', [str(args.baseline.resolve())])
            time.sleep(.2)
            old = frame('before')
            print(path.name, 'before', old[height//2, 8], flush=True)
            p.cmd('set_property', 'glsl-shaders', shaders)
            time.sleep(.2)
        for step in range(5):
            if step:
                msg('drag', .25, .25)
            pose = p.prop('user-data/viewer/image-view')
            data = frame(f'after-{step}')
            cx, cy = round(pose['x']), round(pose['y'])
            # Four strips inside the shader viewport, separate from the native margin.
            top, bottom = pose['top']+4, pose['top']+pose['height']-5
            for strip in (data[top, 4:-4], data[bottom, 4:-4],
                          data[top:bottom, 4], data[top:bottom, -5]):
                assert np.all(strip == bg), (path, strip.min(), strip.max(), bg)
            assert np.max(abs(data[cy, cx]-middle)) <= 1, (path, data[cy, cx], middle)
            # Both scanlines cross flat photo color on either side. Compare all
            # four edges with the exact subpixel footprint, including neighbors.
            for line, center, span in ((data[cy], pose['x'], pose['w']),
                                       (data[:, cx], pose['y'], pose['h'])):
                for boundary in (center-span/2, center+span/2):
                    i = np.arange(int(boundary)-2, int(boundary)+4)
                    cov = np.clip(np.minimum(i+1, center+span/2)-np.maximum(i, center-span/2), 0, 1)
                    expected = bg + cov[:, None]*(outer-bg)
                    assert np.max(abs(line[i]-expected)) <= 2, (path, boundary, line[i], expected)
        print(path.name, 'canvas', bg, 'photo', middle, 'five edge positions passed', flush=True)
assert np.max(abs(refs[0]-refs[1])) > 8, 'Tagged fixture did not exercise ICC conversion'
