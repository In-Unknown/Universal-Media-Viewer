"""Sample visible window sizes and presented pixels during image startup/switches.

Generated asymmetric patterns expose squeezed long images and intermediate poses.
Only this test's processes are controlled. HWND polling is not every DWM scanout.
"""
import argparse, os
import ctypes as c
from ctypes import wintypes as wt
import json
from pathlib import Path
import struct
import threading
import time

import numpy as np
from PIL import Image, ImageDraw
from player_session import Player
from window_capture import window, capture_client, u

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--output', type=Path, required=True)
parser.add_argument('--repeat', type=int, default=2)
parser.add_argument('--switch-only', action='store_true')
args = parser.parse_args()
out = args.output.resolve()
out.mkdir(parents=True, exist_ok=True)
sources = []
for name, size in [('normal', (640, 480)), ('long', (790, 7000)), ('wide', (5000, 480))]:
    im = Image.new('RGB', size, (70, 95, 130))
    draw = ImageDraw.Draw(im)
    for y in range(0, size[1], 160):
        for x in range(0, size[0], 160):
            draw.rectangle((x+20, y+20, x+100, y+100), fill=(210, 80, 55))
    draw.rectangle((150, 120, 250, 220), fill=(45, 200, 85))
    path = out / (name+'.png')
    im.save(path)
    sources.append(path)
    if name == 'normal':
        for orientation in (6, 3, 8):
            path = out / f'rotated-{orientation}.jpg'
            exif = Image.Exif()
            exif[274] = orientation
            im.save(path, quality=98, exif=exif)
            sources.append(path)
        path = out / 'alpha.png'
        transparent = im.copy()
        transparent.putalpha(128)
        transparent.save(path)
        sources.append(path)
    if name == 'long':
        for version, ext in [(1, 'psd'), (2, 'psb')]:
            path = out / ('long.'+ext)
            header = b'8BPS'+struct.pack('>H', version)+bytes(6)+struct.pack('>HIIHH', 3, size[1], size[0], 8, 3)
            pixels = im.tobytes()
            path.write_bytes(header+bytes(8)+bytes(4 if version == 1 else 8)+bytes(2)
                             +b''.join(pixels[ch::3] for ch in range(3)))
            sources.append(path)
        path = out / 'long.tif'
        im.save(path, compression='raw')
        sources.append(path)


def body(image, scale):
    a = np.asarray(image)
    return a[round(48*scale)+8:-round(36*scale)-8, 8:-8, :3].astype(np.int16)


def check_frames(frames, endpoints, scale, label):
    references = [body(im, scale) for im in endpoints]
    bad = []
    for i, im in enumerate(frames):
        actual = body(im, scale)
        if actual.size == 0:
            continue
        # A loading canvas is acceptable; a distorted photo is not.
        if actual.max()-actual.min() <= 1 and actual.mean() <= 33:
            continue
        errors = [float(np.mean(np.max(np.abs(actual-ref), axis=2)>2))
                  for ref in references if actual.shape == ref.shape]
        if not errors or min(errors) > .002:
            im.save(out / f'{label}-bad-{i}.png')
            bad.append(dict(frame=i, errors=errors, size=im.size))
    return bad


runs = []
for source in ([] if args.switch_only else sources):
    for repeat in range(args.repeat):
        label = f'{source.stem}-{source.suffix[1:]}-{repeat}'
        player = Player(out/label, geometry='', isolate_input=True, extra_args=[str(source)]+os.environ.get('VIEWER_TEST_VO_ARGS','').split())
        stop = threading.Event()
        samples, frames = [], []
        begin = time.monotonic()

        def watch():
            while not stop.is_set():
                hwnd = window(player.proc.pid)
                if hwnd and u.IsWindowVisible(hwnd):
                    rect = wt.RECT()
                    u.GetClientRect(hwnd, c.byref(rect))
                    state = [hwnd, rect.right, rect.bottom]
                    if not samples or samples[-1]['state'] != state:
                        samples.append(dict(ms=round((time.monotonic()-begin)*1000, 2), state=state))
                stop.wait(.001)

        def capture():
            while not stop.is_set():
                hwnd = window(player.proc.pid)
                if hwnd and u.IsWindowVisible(hwnd):
                    try:
                        frames.append(capture_client(hwnd))
                    except (AssertionError, OSError):
                        pass  # Window was being created; size watcher still records it.
                stop.wait(.01)

        watchers = [threading.Thread(target=watch), threading.Thread(target=capture)]
        for thread in watchers:
            thread.start()
        try:
            with player as p:
                p.wait(lambda: p.prop('video-out-params'), 15)
                time.sleep(.8)
                stop.set()
                for thread in watchers:
                    thread.join()
                final = capture_client(window(p.proc.pid))
                final.save(out/(label+'-final.png'))
                scale = p.prop('display-hidpi-scale') or 1
                # Tiled TIFF can legitimately display coarser mip levels during
                # upload. Its pixel oracle is image-directory-handoff.py; here
                # it participates in the first-visible-size check only.
                bad = check_frames(frames, [final], scale, label) if source.suffix != '.tif' else []
                row = dict(label=label, sizes=samples, frames=len(frames), bad=bad)
                runs.append(row)
                (out/'startup.json').write_text(json.dumps(runs, indent=2))
                assert len(samples) == 1, ('Intermediate window size', row)
                assert not bad, ('Intermediate image pose', row)
        finally:
            stop.set()
            for thread in watchers:
                thread.join()
            player.close()
        print('startup', label, 'frames', len(frames), 'size', samples[0]['state'][1:], flush=True)

with Player(out/'switch', geometry='1000x800', isolate_input=True, extra_args=[str(sources[0])]+os.environ.get('VIEWER_TEST_VO_ARGS','').split()) as p:
    p.wait(lambda: p.prop('video-out-params'))
    time.sleep(.5)
    hwnd = window(p.proc.pid)
    scale = p.prop('display-hidpi-scale') or 1
    previous = capture_client(hwnd)
    transitions = []
    native_sources = [source for source in sources if source.suffix != '.tif']
    for source in native_sources[1:]:
        p.cmd('loadfile', str(source), 'append')
    positions = list(range(1, len(native_sources)))+list(range(len(native_sources)-2, -1, -1))
    position = 0
    for index, target in enumerate(positions*args.repeat):
        source = native_sources[target]
        p.cmd('script-message-to', 'viewer_playback', 'adjacent', str(target-position))
        frames = []
        end = time.monotonic()+1.3
        while time.monotonic() < end:
            frames.append(capture_client(hwnd))
        current = capture_client(hwnd)
        bad = check_frames(frames, [previous, current], scale, f'switch-{index}')
        row = dict(source=str(source), frames=len(frames), bad=bad)
        transitions.append(row)
        (out/'switch.json').write_text(json.dumps(transitions, indent=2))
        assert not bad, ('Distorted switch', row)
        assert current.size == previous.size, ('Switch resized window', row)
        assert p.prop('playlist-pos') == target, ('Adjacent action selected wrong file', row)
        position = target
        previous = current
        print('switch', index, source.name, 'frames', len(frames), flush=True)
print('PASS startup and transition window pixels', flush=True)
