"""Directory DFS order and live playlist rebuild, through the production player."""
import json
import shutil
import subprocess
import time
from pathlib import Path
from PIL import Image
from player_session import Player, ROOT

out = ROOT / 'portable_config/cache/runtime/flatten-playlist'
out.mkdir(parents=True, exist_ok=True)
ffmpeg = ROOT / 'portable_config/windows/ffmpeg/bin/ffmpeg.exe'
Image.new('RGB', (64, 40), (80, 130, 190)).save(out / 'source.png')
for name, inputs, codec in [
    ('source.mp4', ['-f', 'lavfi', '-i', 'color=s=64x48:r=5:d=60'], ['-c:v', 'libx264']),
    ('source.wav', ['-f', 'lavfi', '-i', 'sine=duration=60'], ['-c:a', 'pcm_s16le']),
]:
    subprocess.run([str(ffmpeg), '-v', 'error', '-y', *inputs, *codec, str(out / name)], check=True)
relative = ['2', '10', '目录2/2', '目录2/10', '目录2/子2/1', '目录2/子10/1', '目录10/1']
probe = out / 'events.lua'
probe.write_text("local n=0;mp.register_event('file-loaded',function() n=n+1;mp.set_property_number('user-data/test/loads',n) end)", encoding='utf8')
reports = []

def paths(p):
    return [Path(e['filename']) for e in p.prop('playlist')]

def toggle(p, enabled, expected, ordered=True, scope=None):
    prior = p.prop('user-data/viewer/playlist-generation') or 0
    current = next(e for e in p.prop('playlist') if e.get('current'))
    loads, pos, paused = p.prop('user-data/test/loads'), p.prop('time-pos'), p.prop('pause')
    loops = [p.prop(k) for k in ('loop-file', 'loop-playlist', 'keep-open')]
    pose = p.prop('glsl-shader-opts') if p.prop('user-data/viewer/mode') == 'image' else None
    start = time.monotonic()
    p.cmd('script-message-to', 'viewer_playlist', 'toggle-flatten', *([scope] if scope else []))
    p.wait(lambda: (p.prop('user-data/viewer/playlist-generation') or 0) > prior, 30)
    time.sleep(.2)
    actual = paths(p)
    assert (actual == expected if ordered else set(actual) == set(expected)), (actual, expected)
    assert p.prop('user-data/viewer/flatten-folders') == enabled
    assert next(e for e in p.prop('playlist') if e.get('current'))['id'] == current['id']
    assert p.prop('user-data/test/loads') == loads, 'Current file was reloaded'
    assert p.prop('pause') == paused
    assert [p.prop(k) for k in ('loop-file', 'loop-playlist', 'keep-open')] == loops
    if pose:assert p.prop('glsl-shader-opts') == pose, 'Image camera changed'
    if pos is not None:
        elapsed = time.monotonic()-start
        assert abs(p.prop('time-pos')-pos) <= (.05 if paused else elapsed+.5), 'Playback jumped'

for mode, ext in [('image', '.png'), ('video', '.mp4'), ('audio', '.wav')]:
    folder = out / mode
    expected = [folder / (f+ext) for f in relative]
    for path in expected:
        path.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(out / ('source'+ext), path)
    (folder / 'ignored.txt').write_text('not media')
    # Wrong suffix does not hide valid image content.
    if mode == 'image':
        renamed = folder / ('目录10/2.psd')
        shutil.copyfile(out / 'source.png', renamed)
        expected.append(renamed)
    with Player(out / (mode+'-player'), isolate_input=True, extra_args=[
        '--autocreate-playlist=same', '--mute=yes', '--script='+str(probe), str(expected[1])]) as p:
        p.wait(lambda: p.prop('user-data/viewer/mode') == mode)
        p.wait(lambda: p.prop('user-data/test/loads'))
        # Audio's default is shuffle; exercise canonical order first.
        if mode == 'audio':p.wait(lambda: p.prop('user-data/viewer/playback-mode') == 'shuffle')
        while p.prop('user-data/viewer/playback-mode') != 'list':
            p.cmd('script-message-to', 'viewer_playback', 'cycle');time.sleep(.05)
        p.cmd('script-message-to', 'viewer_menu', 'toggle');time.sleep(.1)
        p.wait(lambda: p.prop('user-data/viewer/context-menu-layout'))
        menu = p.prop('user-data/viewer/context-menu-layout')
        assert any(e['text'] == '展平文件列表' for e in menu['items']), (mode, menu)
        p.cmd('script-message-to', 'viewer_menu', 'close')
        if mode == 'image':
            p.cmd('script-message-to', 'viewer_ui', 'zoom-center', '1');time.sleep(.3)
        if mode != 'image':p.cmd('seek', 7, 'absolute+exact');time.sleep(.2)
        toggle(p, True, expected)
        assert p.prop('playlist-pos') == 1
        if mode == 'audio':
            p.wait(lambda: (p.prop('user-data/viewer/audio-layout') or {}).get('queue') == len(expected))
        # Root remains fixed while descending through multiple nested levels.
        p.cmd('set_property', 'playlist-pos', 4)
        p.wait(lambda: Path(p.prop('path') or '') == expected[4])
        p.wait(lambda: p.prop('user-data/test/loads') == 2)
        time.sleep(.2)
        assert paths(p) == expected
        toggle(p, False, [expected[4]])
        assert Path(p.prop('user-data/viewer/playlist-directory')) == expected[4].parent
        # Parent scope includes siblings and nested descendants, without reload.
        toggle(p, True, expected[2:6], scope='parent')
        assert p.prop('user-data/viewer/flatten-scope') == 'parent'
        assert Path(p.prop('user-data/viewer/flatten-root')) == expected[2].parent
        toggle(p, True, [expected[4]], scope='current')
        assert p.prop('user-data/viewer/flatten-scope') == 'current'
        toggle(p, True, expected[2:6], scope='parent')
        toggle(p, False, [expected[4]], scope='parent')
        # Freshly enabling now anchors at the current child, not the old root.
        toggle(p, True, [expected[4]])
        toggle(p, False, [expected[4]])
        p.cmd('loadfile', str(expected[1]), 'replace')
        p.wait(lambda: p.prop('user-data/test/loads') == 3)
        time.sleep(.25)
        if mode != 'image':
            # Every policy keeps its state and uses the selected list scope.
            for target in ('shuffle', 'single', 'stop', 'list'):
                p.cmd('script-message-to', 'viewer_playback', 'cycle')
                p.wait(lambda: p.prop('user-data/viewer/playback-mode') == target)
                toggle(p, True, expected, ordered=target != 'shuffle')
                if target == 'shuffle':
                    p.cmd('script-message-to', 'viewer_playback', 'cycle')
                    p.wait(lambda: p.prop('user-data/viewer/playback-mode') == 'single')
                    assert paths(p) == expected, 'Unshuffle lost the new DFS order'
                    for value in ('stop', 'list', 'shuffle'):
                        p.cmd('script-message-to', 'viewer_playback', 'cycle')
                        p.wait(lambda: p.prop('user-data/viewer/playback-mode') == value)
                toggle(p, False, expected[:2], ordered=target != 'shuffle')
            p.cmd('set_property', 'pause', False)
            toggle(p, True, expected)
            toggle(p, False, expected[:2])
            p.cmd('script-message-to', 'viewer_playback', 'shuffle', 'toggle')
            p.wait(lambda: p.prop('user-data/viewer/playback-mode') == 'shuffle')
            toggle(p, True, expected, ordered=False)
            p.cmd('script-message-to', 'viewer_playback', 'shuffle', 'toggle')
            p.wait(lambda: p.prop('user-data/viewer/playback-mode') == 'list')
            assert paths(p) == expected
            toggle(p, False, expected[:2])
        log = (out / (mode+'-player') / 'player.log').read_text(encoding='utf8', errors='replace')
        assert 'Lua error' not in log and 'stack traceback' not in log, log[-4000:]
        reports.append({'mode': mode, 'files': len(expected), 'reloads_on_toggle': 0, 'passed': True})
        print('PASS', mode, flush=True)
# Real Explorer views: descending files AND folders at root and one child.
driver = Path(__file__).with_name('explorer-order-driver.exe').resolve()
if not driver.exists():
    subprocess.run(['C:/msys64/mingw64/bin/g++.exe', '-std=c++17', '-O2', '-municode', '-static',
                    '-o', str(driver), str(driver.with_suffix('.cpp')), '-lole32', '-loleaut32',
                    '-luuid', '-lshell32', '-lpropsys'], check=True)
folder = out / 'image'
handles = []
try:
    for directory in (folder, folder / '目录2'):
        handle = subprocess.check_output([str(driver), 'open', str(directory)], timeout=15).decode().strip()
        handles.append((directory, handle))
        subprocess.run([str(driver), 'sort', str(directory), handle, 'System.ItemNameDisplay', 'desc'], check=True)
    expected = [folder / f for f in ('10.png', '2.png', '目录10/1.png', '目录10/2.psd',
        '目录2/10.png', '目录2/2.png', '目录2/子10/1.png', '目录2/子2/1.png')]
    time.sleep(.3)
    with Player(out / 'explorer-player', isolate_input=True, extra_args=[
        '--autocreate-playlist=same', '--script='+str(probe), str(folder/'10.png')]) as p:
        p.wait(lambda: p.prop('user-data/test/loads'))
        p.wait(lambda: p.prop('user-data/viewer/mode') == 'image' and p.prop('glsl-shader-opts'))
        time.sleep(.3)
        toggle(p, True, expected)
        toggle(p, False, expected[:2])
        reports.append({'case': 'Explorer descending files and folders at two depths', 'passed': True})
        print('PASS Explorer depth-first order', flush=True)
finally:
    for directory, handle in reversed(handles):
        subprocess.run([str(driver), 'close', str(directory), handle], check=True, timeout=10)
mixed = out / 'mixed'
(mixed / 'sub').mkdir(parents=True, exist_ok=True)
mixed_files = [mixed/'1.png', mixed/'sub/2.wav', mixed/'sub/3.mp4']
for file in mixed_files:shutil.copyfile(out/('source'+file.suffix), file)
with Player(out/'mixed-player', isolate_input=True, extra_args=[
    '--autocreate-playlist=filter', '--script='+str(probe), str(mixed_files[0])]) as p:
    p.wait(lambda: p.prop('user-data/viewer/mode') == 'image' and p.prop('glsl-shader-opts'))
    time.sleep(.3)
    toggle(p, True, mixed_files)
    toggle(p, False, mixed_files[:1])
    reports.append({'case': 'Configured mixed media filter preserved', 'passed': True})
    print('PASS mixed media filter', flush=True)
(out / 'report.json').write_text(json.dumps(reports, indent=2), encoding='utf8')
