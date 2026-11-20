"""Content-based cover and stable taskbar identity regression (Windows)."""
import os
import subprocess
import time
from pathlib import Path
from PIL import Image
from player_session import Player, ROOT
from window_capture import window

out = Path(os.environ['TEMP']) / 'viewer-content-identity'
out.mkdir(exist_ok=True)
(out / 'code.ts').write_text('export const value: number = 42;\n')
Image.new('RGB', (320, 240), (190, 90, 30)).save(out / 'photo.ts', format='PNG')
Image.new('RGB', (320, 240), (20, 150, 90)).save(out / 'next.png')
subprocess.run(['ffmpeg', '-v', 'error', '-y', '-f', 'lavfi', '-i',
                'color=c=blue:s=320x240:d=2', '-c:v', 'mpeg2video', '-f', 'mpegts',
                str(out / 'movie.ts')], check=True)
worker = ROOT / 'portable_config/windows/cover-worker.exe'
for name, kind in [('code.ts', None), ('photo.ts', 'image'), ('movie.ts', 'video')]:
    r = subprocess.run([str(worker), '--icon', str(out / name)],
                       capture_output=True, timeout=40)
    assert (r.returncode == 0) == (kind is not None), (name, r.returncode)
    if kind:
        icon = Path(r.stdout.decode())
        assert icon.with_suffix('.kind').read_bytes().decode('utf-16le') == kind
        assert icon.with_suffix('.validated').exists()
    print(name, kind or 'no thumbnail', flush=True)
with Player(out / 'switch') as p:
    previous = None
    for name, kind in [('photo.ts', 'image'), ('next.png', 'image'), ('movie.ts', 'video')]:
        p.cmd('loadfile', str(out / name))
        p.wait(lambda: p.prop('user-data/viewer/mode') == kind)
        p.wait(lambda: (p.prop('user-data/viewer/taskbar-label') or {}).get('filename') == name)
        time.sleep(.8)
        current = window(p.proc.pid), p.prop('user-data/viewer/taskbar-label')['app_id']
        assert previous is None or current == previous, (previous, current)
        previous = current
        print(name, current, flush=True)
    assert 'Lua error:' not in (out / 'switch/player.log').read_text(errors='replace')
