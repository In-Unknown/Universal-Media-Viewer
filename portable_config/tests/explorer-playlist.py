"""Real Explorer view order -> native/adapted image and video directory lists.

Creates and closes only its own temporary Explorer window. Independent expected
orders come from file names/timestamps, not from the helper under test.
"""
import argparse
import ctypes
import functools
import json
import os
from pathlib import Path
import shutil
import struct
import subprocess
import sys
import time

from PIL import Image
from player_session import Player, ROOT
sys.stdout.reconfigure(encoding='utf-8')

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--output', type=Path, required=True)
args = parser.parse_args()
out = args.output.resolve()
out.mkdir(parents=True, exist_ok=True)
images = out/'images'
images.mkdir(exist_ok=True)
im = Image.new('RGB', (32, 20), (80, 130, 190))
for name in ('1.png', '2.png', '10.png', '详情页.png', '详情页-1.png'):
    im.save(images/name)
pixels = im.tobytes()
(images/'3.psd').write_bytes(b'8BPS'+struct.pack('>H', 1)+bytes(6)
    +struct.pack('>HIIHH', 3, 20, 32, 8, 3)+bytes(12)+bytes(2)
    +b''.join(pixels[channel::3] for channel in range(3)))
im.save(images/'4.tif', compression='raw')
files = list(images.iterdir())
for index, path in enumerate(files):
    os.utime(path, (1700000000+index*3600, 1700000000+index*3600))
compare = ctypes.WinDLL('shlwapi').StrCmpLogicalW
compare.argtypes = [ctypes.c_wchar_p, ctypes.c_wchar_p]
natural = sorted(files, key=functools.cmp_to_key(lambda a, b: compare(a.name, b.name)))
driver = Path(__file__).with_name('explorer-order-driver.exe').resolve()
subprocess.run(['C:/msys64/mingw64/bin/g++.exe', '-std=c++17', '-O2', '-municode', '-static',
    '-Wall', '-Wextra', '-o', str(driver), str(driver.with_suffix('.cpp')),
    '-lole32', '-loleaut32', '-luuid', '-lshell32', '-lpropsys'], check=True, timeout=30)
helper = ROOT/'portable_config/windows/explorer-order.exe'
reports = []


def run(source, expected, ordering, label):
    with Player(out/label, isolate_input=True, extra_args=['--autocreate-playlist=same', str(source)]) as p:
        p.wait(lambda: p.prop('user-data/viewer/source-playlist'), 10)
        p.wait(lambda: p.prop('video-out-params'), 15)
        time.sleep(.15)
        actual = [Path(item['filename']) for item in p.prop('playlist')]
        status = p.prop('user-data/viewer/source-playlist')
        assert actual == expected, (label, actual, expected, status)
        assert status['order'] == ordering, (label, status)
        position = expected.index(source)
        assert p.prop('playlist-pos') == position, (label, p.prop('playlist-pos'), position)
        target = position+1 if position+1<len(expected) else position-1
        p.cmd('script-message-to', 'viewer_playback', 'adjacent', str(target-position))
        p.wait(lambda: p.prop('playlist-pos') == target)
        p.wait(lambda: Path(p.prop('path') or '') == expected[target])
        if source.suffix == '.mp4':
            assert p.prop('user-data/viewer/playback-mode') == 'list'
            p.cmd('script-message-to', 'viewer_playback', 'cycle')
            p.wait(lambda: p.prop('user-data/viewer/playback-mode') == 'shuffle')
            for _ in range(3):
                p.cmd('script-message-to', 'viewer_playback', 'cycle')
            p.wait(lambda: p.prop('user-data/viewer/playback-mode') == 'list')
            assert [Path(item['filename']) for item in p.prop('playlist')] == expected
        reports.append(dict(case=label, order=ordering, position=position, files=[f.name for f in actual]))
        print('PASS', label, 'index', position, flush=True)


# With no matching Explorer view, all decoder routes share Windows natural order.
for source in (images/'1.png', images/'3.psd', images/'4.tif', natural[-1]):
    run(source, natural, 'natural-name', 'fallback-'+source.stem)


def explorer_cases(folder, cases):
    handle = subprocess.check_output([str(driver), 'open', str(folder)], timeout=15).decode().strip()
    try:
        for prop, direction, expected, source, label in cases:
            subprocess.run([str(driver), 'sort', str(folder), handle, prop, direction], check=True, timeout=10)
            subprocess.run([str(driver), 'select', str(folder), handle, source.name], check=True, timeout=10)
            deadline = time.monotonic()+5
            while True:
                view = json.loads(subprocess.check_output([str(helper), str(source)], timeout=3))
                if [Path(f) for f in view['files']] == expected:
                    break
                assert time.monotonic()<deadline, (label, view, expected)
                time.sleep(.1)
            run(source, expected, 'explorer', label)
    finally:
        subprocess.run([str(driver), 'close', str(folder), handle], check=True, timeout=10)


descending = list(reversed(natural))
dated = sorted(files, key=lambda f: f.stat().st_mtime, reverse=True)
explorer_cases(images, [
    ('System.ItemNameDisplay', 'asc', natural, images/'3.psd', 'explorer-name-asc-adapter'),
    ('System.ItemNameDisplay', 'desc', descending, descending[0], 'explorer-name-desc-first'),
    ('System.ItemNameDisplay', 'desc', descending, images/'4.tif', 'explorer-name-desc-tiff'),
    ('System.DateModified', 'desc', dated, dated[0], 'explorer-date-desc-first'),
])
videos = out/'videos'
videos.mkdir(exist_ok=True)
ffmpeg = ROOT/'portable_config/windows/ffmpeg/bin/ffmpeg.exe'
subprocess.run([str(ffmpeg), '-v', 'error', '-y', '-f', 'lavfi', '-i', 'color=s=64x48:d=3:r=5',
    '-c:v', 'libx264', '-threads', '1', str(videos/'1.mp4')], check=True, timeout=15)
for name in ('2.mp4', '10.mp4'):
    shutil.copyfile(videos/'1.mp4', videos/name)
video_order = [videos/name for name in ('1.mp4', '2.mp4', '10.mp4')]
run(video_order[0], video_order, 'natural-name', 'video-default-sequential')
explorer_cases(videos, [('System.ItemNameDisplay', 'desc', list(reversed(video_order)), video_order[-1], 'video-explorer-desc-first')])

# Explicit file lists and autocreate=no must retain user order/membership.
playlist = out/'explicit.m3u'
playlist.write_text('\n'.join(str(path) for path in descending)+'\n', encoding='utf-8')
for source, policy, expected in [(playlist, 'same', descending), (natural[0], 'no', [natural[0]])]:
    with Player(out/('explicit' if source==playlist else 'disabled'), isolate_input=True,
                extra_args=['--autocreate-playlist='+policy, str(source)]) as p:
        p.wait(lambda: p.prop('video-out-params'))
        assert [Path(item['filename']) for item in p.prop('playlist')] == expected
(out/'report.json').write_text(json.dumps(reports, ensure_ascii=False, indent=2), encoding='utf-8')
print('PASS Explorer order, native/adapter parity, original index, arrows, explicit lists and shuffle opt-in')
