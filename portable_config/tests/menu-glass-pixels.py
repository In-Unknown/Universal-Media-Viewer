"""Check parent and child menu blur against a synthetic high-frequency canvas."""
from pathlib import Path
import time
import numpy as np
from PIL import Image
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
            extra_args=[str(media)]) as p:
    p.wait(lambda: p.prop('user-data/viewer/mode') == 'image')
    def shot(name):
        path = out / name
        p.cmd('screenshot-to-file', str(path), 'window')
        p.wait(path.exists)
        return np.asarray(Image.open(path).convert('RGB'), dtype=np.int16)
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
    x0 = int(child['x'] + child['w'] + 35)
    x1 = min(after.shape[1], x0 + 25)
    y0 = int(child['y'] + child['h'] * .3)
    y1 = int(child['y'] + child['h'] * .7)
    assert x1 > x0 and y1 > y0
    outside_change = np.abs(after[y0:y1, x0:x1] - before[y0:y1, x0:x1]).mean()
    assert outside_change < 2, outside_change
    print('PASS no displaced blur outside submenu', round(float(outside_change), 3), flush=True)
