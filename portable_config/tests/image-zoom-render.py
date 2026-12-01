"""Windows rendered-pixel regression. Requires numpy and Pillow; no UI focus.

python portable_config/tests/image-zoom-render.py --output <artifact directory>
Measures actual feature centroids through a single wheel notch, including native
mpv as a control. Numeric camera/OSD bounds alone cannot detect crop jitter.
"""
import argparse
import json
import os
from pathlib import Path
import subprocess
import time

import numpy as np
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[2]
parser = argparse.ArgumentParser()
parser.add_argument('--output', type=Path, required=True)
args = parser.parse_args()
args.output.mkdir(parents=True, exist_ok=True)
fixture = args.output / 'fiducials.png'
im = Image.new('RGB', (1600, 1000), (80, 80, 80))
draw = ImageDraw.Draw(im)
for x in range(0, 1600, 40):
    draw.line((x, 0, x, 1000), fill=(100, 100, 100))
for y in range(0, 1000, 40):
    draw.line((0, y, 1600, y), fill=(100, 100, 100))
for x, y in [(400, 300), (800, 500), (1200, 700)]:
    draw.ellipse((x-5, y-5, x+5, y+5), fill=(0, 255, 0))
im.save(fixture)
pipe = r'\\.\pipe\mpv-render-regression-' + str(os.getpid())
process = subprocess.Popen([
    str(ROOT / 'build/runtime/mpv.exe'), '--config-dir=' + str(ROOT / 'portable_config'),
    '--load-scripts=no', '--script=' + str(Path(__file__).with_name('image-zoom-probe.lua')),
    '--vo=gpu-next', '--geometry=1200x900+6000+0', '--focus-on=never',
    '--autocreate-playlist=no', '--input-ipc-server=' + pipe,
    '--log-file=' + str(args.output / 'mpv.log'), str(fixture),
], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
connection = None
serial = 0


def cmd(*command):
    global serial
    serial += 1
    connection.write((json.dumps({'command': command, 'request_id': serial}) + '\n').encode())
    while True:
        line = bytearray()
        while not line.endswith(b'\n'):
            byte = connection.read(1)
            assert byte, 'mpv closed IPC unexpectedly'
            line.extend(byte)
        reply = json.loads(line)
        if reply.get('request_id') == serial:
            assert reply['error'] == 'success', reply
            return reply.get('data')


def message(*values):
    cmd('script-message-to', 'image_zoom_probe', *map(str, values))
    time.sleep(.045)  # Submit the requested pose before requesting its screenshot.


def centroid(path, mx, my):
    data = np.asarray(Image.open(path).convert('RGB'), dtype=float)
    x, y = int(mx)-18, int(my)-18
    crop = data[y:y+37, x:x+37]
    weights = np.maximum(0, crop[:, :, 1] - np.maximum(crop[:, :, 0], crop[:, :, 2]) - 10)
    assert weights.sum() > 100, 'Tracked image feature vanished'
    yy, xx = np.indices(weights.shape)
    return float((weights*(xx+x)).sum()/weights.sum()), float((weights*(yy+y)).sum()/weights.sum())


try:
    for _ in range(100):
        try:
            connection = open(pipe, 'r+b', buffering=0)
            break
        except OSError:
            time.sleep(.05)
    assert connection, 'mpv IPC did not start'
    time.sleep(.6)
    reports = []
    cases = [(b, r, d, 0) for b, r, d in [('native', 0, .16), ('shader', 0, .16),
             ('shader', 0, -.16), ('shader', 90, .16), ('shader', 180, .16), ('shader', 270, -.16)]]
    cases += [('shader', 0, .16, .8), ('shader', 90, -.16, .6)]
    for backend, rotation, delta, initial_zoom in cases:
        message('init', 'native')
        cmd('set_property', 'video-rotate', rotation)
        time.sleep(.2)
        message('init', backend)
        time.sleep(.3)
        aspect = 1.6 if rotation % 180 == 0 else 1/1.6
        h = min(732, 1200/aspect)
        w = h*aspect
        u, v = .25, .3
        if rotation == 90:
            u, v = 1-v, u
        elif rotation == 180:
            u, v = 1-u, 1-v
        elif rotation == 270:
            u, v = v, 1-u
        cx, cy, start = 600, 462, 0
        if initial_zoom:
            message('wheel', initial_zoom, cx, cy)
            message('step', .3)
            message('drag', 140, 60)
            cx += 140
            cy += 60
            w *= 2**initial_zoom
            h *= 2**initial_zoom
            start = .3
        track_x, track_y = round(cx+(u-.5)*w), round(cy+(v-.5)*h)
        mx, my = track_x, track_y
        if initial_zoom:
            mx += 40
            my -= 30
        case = args.output / f'{backend}-{rotation}-{delta}-{initial_zoom}'
        case.mkdir(exist_ok=True)
        message('wheel', delta, mx, my)
        frames = []
        for i in range(34):
            t = i/33
            message('step', start+t*.28)
            path = case / f'{i:02}.png'
            cmd('screenshot-to-file', str(path), 'window')
            x, y = centroid(path, track_x, track_y)
            z = delta*t**3*(10-15*t+6*t*t)
            frames.append({'z': z, 'x': x, 'y': y})
        x0, y0 = frames[0]['x'], frames[0]['y']
        for frame in frames:
            frame['dx'] = frame['x'] - (mx+(x0-mx)*2**frame['z'])
            frame['dy'] = frame['y'] - (my+(y0-my)*2**frame['z'])
        error = [max(f[k] for f in frames)-min(f[k] for f in frames) for k in ('dx', 'dy')]
        report = {'backend': backend, 'rotation': rotation, 'delta': delta, 'initial_zoom': initial_zoom, 'error_px': error, 'frames': frames}
        reports.append(report)
        (case / 'measurements.json').write_text(json.dumps(report, indent=2))
        print(backend, rotation, delta, 'initial zoom', initial_zoom, 'rendered trajectory error px:', error, flush=True)
        if backend == 'shader':
            assert max(error) < .25, 'Rendered image has spatial jitter despite continuous camera values'
    (args.output / 'results.json').write_text(json.dumps(reports, indent=2))
finally:
    if connection:
        try:
            cmd('quit')
        except (OSError, AssertionError):
            pass
        connection.close()
    try:
        process.wait(timeout=4)
    except subprocess.TimeoutExpired:
        process.terminate()
        process.wait(timeout=4)
