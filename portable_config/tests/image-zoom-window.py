"""Check presented Windows pixels after wheel input, without mpv screenshots.

Requires Pillow and numpy. Run with --output <artifact directory>.
PrintWindow reads this test process's window; it does not request a new mpv
screenshot render, which can conceal a stale libplacebo display cache.
"""
import argparse
import ctypes as c
from ctypes import wintypes as wt
import json
import os
from pathlib import Path
import struct
import subprocess
import time

import numpy as np
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[2]
parser = argparse.ArgumentParser()
parser.add_argument('--output', type=Path, required=True)
parser.add_argument('--cadence', action='store_true')
parser.add_argument('--single-notch', action='store_true')
parser.add_argument('--exclude-script', action='append', default=[])
parser.add_argument('--mpv-option', action='append', default=[])
args = parser.parse_args()
args.output.mkdir(parents=True, exist_ok=True)
fixture = args.output / 'window-zoom-fixture.jpg'
im = Image.new('RGB', (1600, 1000), (70, 85, 100))
draw = ImageDraw.Draw(im)
for x in range(0, 1600, 40):
    draw.line((x, 0, x, 1000), fill=(160, 170, 180), width=3)
for y in range(0, 1000, 40):
    draw.line((0, y, 1600, y), fill=(160, 170, 180), width=3)
draw.ellipse((300, 200, 700, 600), fill=(70, 220, 100))
im.save(fixture, quality=95)

u, g = c.WinDLL('user32'), c.WinDLL('gdi32')
u.SetProcessDPIAware()  # Only the test process; prevent virtualized capture sizes.
u.GetWindowDC.argtypes = [wt.HWND]
u.GetWindowDC.restype = wt.HDC
u.GetWindowRect.argtypes = [wt.HWND, c.POINTER(wt.RECT)]
u.GetWindowThreadProcessId.argtypes = [wt.HWND, c.POINTER(wt.DWORD)]
u.GetClassNameW.argtypes = [wt.HWND, wt.LPWSTR, c.c_int]
u.PrintWindow.argtypes = [wt.HWND, wt.HDC, wt.UINT]
u.ReleaseDC.argtypes = [wt.HWND, wt.HDC]
g.CreateCompatibleDC.argtypes = [wt.HDC]
g.CreateCompatibleDC.restype = wt.HDC
g.CreateCompatibleBitmap.argtypes = [wt.HDC, c.c_int, c.c_int]
g.CreateCompatibleBitmap.restype = wt.HBITMAP
g.SelectObject.argtypes = [wt.HDC, wt.HGDIOBJ]
g.SelectObject.restype = wt.HGDIOBJ
g.GetDIBits.argtypes = [wt.HDC, wt.HBITMAP, wt.UINT, wt.UINT, c.c_void_p, c.c_void_p, wt.UINT]
g.DeleteObject.argtypes = [wt.HGDIOBJ]
g.DeleteDC.argtypes = [wt.HDC]

pipe = r'\\.\pipe\mpv-window-zoom-' + str(os.getpid())
startup = subprocess.STARTUPINFO()
startup.dwFlags |= subprocess.STARTF_USESHOWWINDOW
startup.wShowWindow = 0
proc = subprocess.Popen([
    str(ROOT / 'build/runtime/mpv.exe'), '--config-dir=' + str(ROOT / 'portable_config'),
    '--idle=yes', '--script-opts=viewer_lifecycle-allow_idle=yes',
    '--geometry=1200x900+6000+0', '--focus-on=never', '--window-minimized=yes',
    '--autocreate-playlist=no', '--input-ipc-server=' + pipe,
    '--log-file=' + str(args.output / 'mpv.log'),
    *['--'+option for option in args.mpv_option],
    *(['--load-scripts=no', '--script='+str(Path(__file__).parent/'cadence/viewer-ui.lua'),
       *['--script='+str(p) for p in sorted((ROOT/'portable_config/scripts').glob('*.lua')) if p.name!='viewer-ui.lua' and p.name not in args.exclude_script],
       '--glsl-shaders='+str(Path(__file__).with_name('image-cadence.glsl'))] if args.cadence else []),
    str(fixture),
], startupinfo=startup, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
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
            assert byte, 'mpv closed IPC'
            line.extend(byte)
        reply = json.loads(line)
        if reply.get('request_id') == serial:
            assert reply['error'] == 'success', reply
            return reply.get('data')


def capture(hwnd):
    rect = wt.RECT()
    assert u.GetWindowRect(hwnd, c.byref(rect))
    w, h = rect.right-rect.left, rect.bottom-rect.top
    assert (w, h) == (1200, 900), (w, h)
    dc = u.GetWindowDC(hwnd)
    mem = g.CreateCompatibleDC(dc)
    bitmap = g.CreateCompatibleBitmap(dc, w, h)
    old = g.SelectObject(mem, bitmap)
    try:
        assert u.PrintWindow(hwnd, mem, 2), 'Cannot read the test window'
        header = struct.pack('<IiiHHIIiiII', 40, w, -h, 1, 32, 0, w*h*4, 0, 0, 0, 0) + bytes(1024)
        pixels = c.create_string_buffer(w*h*4)
        assert g.GetDIBits(mem, bitmap, 0, h, pixels, header, 0)
        return Image.frombytes('RGB', (w, h), pixels.raw, 'raw', 'BGRX')
    finally:
        g.SelectObject(mem, old)
        g.DeleteObject(bitmap)
        g.DeleteDC(mem)
        u.ReleaseDC(hwnd, dc)


try:
    for _ in range(100):
        try:
            connection = open(pipe, 'r+b', buffering=0)
            break
        except OSError:
            time.sleep(.05)
    assert connection, 'mpv did not start'
    time.sleep(.8)
    cmd('set_property', 'window-minimized', False)
    cmd('set_property', 'geometry', '1200x900+6000+0')
    time.sleep(.4)
    windows = []

    @c.WINFUNCTYPE(wt.BOOL, wt.HWND, wt.LPARAM)
    def enum(hwnd, _):
        pid = wt.DWORD()
        u.GetWindowThreadProcessId(hwnd, c.byref(pid))
        if pid.value == proc.pid:
            name = c.create_unicode_buffer(256)
            u.GetClassNameW(hwnd, name, 256)
            if name.value.lower() == 'mpv':
                windows.append(hwnd)
        return True

    u.EnumWindows(enum, 0)
    assert len(windows) == 1, windows
    hwnd = windows[0]
    assert cmd('get_property', 'user-data/viewer/mode') == 'image'
    assert cmd('get_property', 'interpolation-preserve') is False
    original_fps_override=cmd('get_property','display-fps-override')
    cmd('mouse', 350, 300)
    time.sleep(.15)
    if args.cadence:
        display_hz=cmd('get_property','display-fps')
        print('display-fps',display_hz,flush=True)
        samples=[]
        if args.single_notch:
            cmd('keypress','WHEEL_UP')
        else:
            cmd('script-message-to','viewer_ui','zoom','2')
        started=time.perf_counter()
        next_input=.1
        while time.perf_counter()-started<1.5:
            now=time.perf_counter()-started
            if not args.single_notch and now>=next_input and now<1.1:
                cmd('script-message-to','viewer_ui','zoom','.08')
                next_input+=.1
            shot=capture(hwnd)
            frame=shot.getpixel((40,110));stamp=shot.getpixel((100,110))
            samples.append({'t':time.perf_counter()-started,'frame':sum(v*256**i for i,v in enumerate(frame)),
                            'sample_ms':sum(v*256**i for i,v in enumerate(stamp))})
            time.sleep(.003)
        shot.save(args.output/'cadence.png')
        (args.output/'cadence.json').write_text(json.dumps(samples,indent=2))
        # Decode the rendered frame counter, so capture itself may skip frames
        # without falsely attributing those skips to the renderer. Discard startup
        # pipeline fill and the settling tail. Times label the camera sample used
        # by each rendered frame, not the monitor's scan-out timestamp.
        interval=(.07,.24) if args.single_notch else (.3,1.05)
        active=[s for s in samples if interval[0]<s['t']<interval[1]]
        assert len(active)>1, 'Too few window captures to measure cadence'
        first,last=active[0],active[-1]
        assert last['sample_ms']>first['sample_ms'], 'Shader camera updates never reached the window'
        rate=1000*(last['frame']-first['frame'])/(last['sample_ms']-first['sample_ms'])
        gaps=[b['sample_ms']-a['sample_ms'] for a,b in zip(active,active[1:]) if b['frame']==a['frame']+1]
        assert len(gaps)>=8, 'Too few consecutive rendered frames to measure sample gaps'
        report={'display_hz':display_hz,'rendered_fps':rate,
                'consecutive_frame_sample_gaps_ms':gaps,'p95_sample_gap_ms':float(np.percentile(gaps,95))}
        (args.output/'cadence-summary.json').write_text(json.dumps(report,indent=2))
        print(json.dumps(report),flush=True)
        assert rate>=display_hz*.93, 'Rendered animation falls behind the display refresh rate'
        assert report['p95_sample_gap_ms']<1000/display_hz*1.5, 'Camera samples pause for too long between rendered frames'
        assert cmd('get_property','display-fps-override')==original_fps_override
        cmd('quit')
        raise SystemExit(0)
    for index, key in enumerate(['WHEEL_UP', 'WHEEL_DOWN']):
        before = capture(hwnd)
        before.save(args.output / f'{index}-before.png')
        previous = np.asarray(before)[100:800].astype(np.int16)
        assert previous.std() > 10, 'Capture contains no image detail'
        changed, samples = 0, 0
        cmd('keypress', key)  # Exercise input.conf/section routing, not script-message.
        start = time.monotonic()
        while time.monotonic()-start < .4:
            current_image = capture(hwnd)
            current = np.asarray(current_image)[100:800].astype(np.int16)
            if np.count_nonzero(np.max(np.abs(current-previous), axis=2) > 5) > 500:
                changed += 1
            previous = current
            samples += 1
            time.sleep(.008)
        current_image.save(args.output / f'{index}-after.png')
        print(key, 'changed presented frames:', changed, '/', samples, flush=True)
        assert changed >= 4, 'Wheel changed camera values but the window did not animate'
        assert cmd('get_property','display-fps-override')==original_fps_override
    cmd('script-message-to', 'viewer_ui', 'file-mode', 'video')
    time.sleep(.15)
    assert cmd('get_property', 'interpolation-preserve') is True
    assert cmd('get_property','display-fps-override')==original_fps_override
    print('PASS window animates without menu/screenshot; video cache setting restored', flush=True)
finally:
    if connection:
        try:
            cmd('quit')
        except (OSError, AssertionError):
            pass
        connection.close()
    try:
        proc.wait(timeout=4)
    except subprocess.TimeoutExpired:
        proc.terminate()
        proc.wait(timeout=4)
