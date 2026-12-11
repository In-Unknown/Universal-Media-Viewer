"""Check parent and child menu blur against a synthetic high-frequency canvas."""
from pathlib import Path
import time
import numpy as np
from PIL import Image, ImageGrab
import ctypes as c
from ctypes import wintypes as wt
from window_capture import window,u
from player_session import Player, ROOT

out = ROOT / 'portable_config/cache/menu-glass-pixels'
out.mkdir(parents=True, exist_ok=True)
y, x = np.indices((800, 1280))
checker = ((x // 5 + y // 5) % 2).astype(np.uint8)
pixels = np.where(checker[..., None] == 0, np.array([45, 55, 65]),
                  np.array([190, 200, 210])).astype(np.uint8)
media = out / 'checker.png'
Image.fromarray(pixels).save(media)

with Player(out / 'player', geometry='1600x900+20+20', isolate_input=True,
            extra_args=['--ontop=yes',str(media)]) as p:
    p.wait(lambda: p.prop('user-data/viewer/mode') == 'image')
    p.wait(lambda:p.prop('user-data/viewer/mode')=='image')
    hwnd=p.wait(lambda:window(p.proc.pid));time.sleep(.4)
    u.WindowFromPoint.argtypes=[wt.POINT];u.WindowFromPoint.restype=wt.HWND
    def shot(name):
        origin=wt.POINT();u.ClientToScreen(hwnd,c.byref(origin))
        d=p.prop('osd-dimensions');w,h=d['w'],d['h']
        assert origin.x>=0 and origin.y>=0
        for px,py in [(64,64),(w-65,64),(64,h-65),(w-65,h-65),(w//2,h//2)]:
            target=u.WindowFromPoint(wt.POINT(origin.x+px,origin.y+py));pid=wt.DWORD();u.GetWindowThreadProcessId(target,c.byref(pid))
            assert pid.value==p.proc.pid,'Synthetic window is obscured; refuse desktop capture'
        image=ImageGrab.grab(bbox=(origin.x,origin.y,origin.x+w,origin.y+h),include_layered_windows=True).convert('RGB')
        # Exclude the transparent outer corners of our synthetic test window.
        for x,y in [(0,0),(w-64,0),(0,h-64),(w-64,h-64)]:image.paste((0,0,0),(x,y,x+64,y+64))
        image.save(out/name)
        return np.asarray(image,dtype=np.int16)
    before = shot('before.png')
    p.cmd('mouse', 100, 100)
    p.cmd('script-message-to', 'viewer_menu', 'toggle')
    p.wait(lambda: len((p.prop('user-data/viewer/context-menu-layout') or {}).get('panels', [])) == 1)
    panels = p.prop('user-data/viewer/context-menu-layout')['panels']
    item = next(entry for entry in panels[0]['items'] if entry['text'] == '展平文件列表')
    p.cmd('mouse', int(panels[0]['x'] + 80), int(item['y'] + panels[0]['row'] / 2))
    p.cmd('keydown', 'MBTN_LEFT'); p.cmd('keyup', 'MBTN_LEFT')
    p.wait(lambda: len((p.prop('user-data/viewer/context-menu-layout') or {}).get('panels', [])) == 2)
    time.sleep(.12)
    panels = p.prop('user-data/viewer/context-menu-layout')['panels']
    after = shot('after.png')
    assert before.shape == after.shape
    if p.prop('user-data/viewer/context-menu-layout').get('backdrop')=='popup':
        assert float((p.prop('glsl-shader-opts') or {}).get('viewer-menu-glass/enabled',0))==0
    else:
        assert float(p.prop('glsl-shader-opts')['viewer-menu-glass/panel_count']) == 2
    for panel in panels:
        left = int(panel['x'] + panel['w'] * .78)
        right = int(panel['x'] + panel['w'] * .88)
        top = int(panel['y'] + panel['h'] * .2)
        bottom = int(panel['y'] + panel['h'] * .8)
        a = before[top:bottom, left:right]
        b = after[top:bottom, left:right]
        assert a.size and b.size
        original_edges = np.abs(np.diff(a, axis=1)).mean()
        blurred_edges = np.abs(np.diff(b, axis=1)).mean()
        assert blurred_edges < original_edges * .45, (original_edges, blurred_edges)
        print('PASS panel blur', round(float(blurred_edges / original_edges), 3), flush=True)
    child = panels[1]
    x0 = int(child['x'] + child['w'] + 24*child['s'] + 8)
    x1 = min(after.shape[1], x0 + 25)
    y0 = int(child['y'] + child['h'] * .3)
    y1 = int(child['y'] + child['h'] * .7)
    assert x1 > x0 and y1 > y0
    outside_change = np.abs(after[y0:y1, x0:x1] - before[y0:y1, x0:x1]).mean()
    assert outside_change < 2, outside_change
    print('PASS no displaced blur outside submenu', round(float(outside_change), 3), flush=True)
