"""Check initial ultra-wide/tall image crop, camera anchor and window fit on Windows."""
import ctypes as c
import os
from ctypes import wintypes as w
from pathlib import Path
import time

from PIL import Image

from player_session import Player
from window_capture import window

ROOT = Path(__file__).resolve().parents[2]
out = Path(os.environ['TEMP']) / 'mpv-image-window-fit'
out.mkdir(exist_ok=True)
u = c.WinDLL('user32', use_last_error=True)


class RECT(c.Structure):
    _fields_ = [('left', w.LONG), ('top', w.LONG), ('right', w.LONG), ('bottom', w.LONG)]


class MONITORINFO(c.Structure):
    _fields_ = [('cbSize', w.DWORD), ('rcMonitor', RECT), ('rcWork', RECT), ('dwFlags', w.DWORD)]


u.GetWindowRect.argtypes = [w.HWND, c.POINTER(RECT)]
u.MonitorFromWindow.argtypes = [w.HWND, w.DWORD]
u.GetMonitorInfoW.argtypes = [w.HMONITOR, c.POINTER(MONITORINFO)]

for name, size, aspect, edge in (
        ('wide', (4000, 1000), 16/9, 'left'),
        ('tall', (900, 1800), 9/16, 'top'),
        ('wide-large', (12000, 3000), 16/9, 'left'),
        ('tall-large', (3000, 12000), 9/16, 'top')):
    path = out / f'{name}.png'
    Image.new('RGB', size, (92, 124, 156)).save(path)
    with Player(out / name, isolate_input=True, geometry='800x600+0+0', extra_args=[str(path)]) as p:
        p.wait(lambda: p.prop('video-out-params'))
        hwnd = p.wait(lambda: window(p.proc.pid))
        time.sleep(.25)
        opts = p.prop('glsl-shader-opts')
        d = p.prop('osd-dimensions')
        top = round(d['h'] * float(p.prop('video-margin-ratio-top')))
        bottom = round(d['h'] * float(p.prop('video-margin-ratio-bottom')))
        view_aspect = d['w'] / (d['h']-top-bottom)
        assert abs(view_aspect/aspect-1) < .025, (name, view_aspect, aspect, d)
        center_x = float(opts['viewer-image-transform/center_x'])
        center_y = float(opts['viewer-image-transform/center_y'])
        span_x = float(opts['viewer-image-transform/span_x'])
        span_y = float(opts['viewer-image-transform/span_y'])
        if edge == 'left':
            assert abs(center_x-span_x/2) < .002, (name, center_x, span_x)
            assert abs(center_y-.5) < .002, (name, center_y)
        else:
            assert abs(center_y-span_y/2) < .002, (name, center_y, span_y)
            assert abs(center_x-.5) < .002, (name, center_x)
        rect, mon = RECT(), MONITORINFO()
        assert u.GetWindowRect(hwnd, c.byref(rect))
        mon.cbSize = c.sizeof(mon)
        assert u.GetMonitorInfoW(u.MonitorFromWindow(hwnd, 2), c.byref(mon))
        ww, wh = rect.right-rect.left, rect.bottom-rect.top
        mw, mh = mon.rcMonitor.right-mon.rcMonitor.left, mon.rcMonitor.bottom-mon.rcMonitor.top
        assert ww <= mw*.70+2 and wh <= mh*.80+2, (name, ww, wh, mw, mh)
        if name.endswith('large'):
            assert ww >= mw*.68 or wh >= mh*.78, (name, ww, wh, mw, mh)
        else:
            assert ww <= mw*.70+2 and wh <= mh*.80+2, (name, ww, wh, mw, mh)
        print(name, 'viewport', d['w'], d['h']-top-bottom,
              'window', ww, wh, 'camera', round(center_x, 5), round(center_y, 5), flush=True)
