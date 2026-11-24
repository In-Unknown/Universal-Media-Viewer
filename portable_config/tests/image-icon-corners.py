"""Check image ICO pixels, legacy cache upgrade, and real PSD/PSB worker output."""
import json
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT/'portable_config/cache/runtime/image-icon-corners'
OUT.mkdir(parents=True, exist_ok=True)
DRIVER = OUT/'corners.exe'
WORKER = ROOT/'portable_config/windows/cover-worker.exe'
subprocess.run(['g++', '-std=c++17', '-municode', '-O2', '-static',
    str(Path(__file__).with_suffix('.cpp')), '-o', str(DRIVER),
    '-lole32', '-luuid', '-lshlwapi', '-lshell32', '-ladvapi32',
    '-lwindowscodecs', '-lbcrypt', '-lgdi32'], check=True)
sizes = (16, 20, 24, 32, 40, 48, 64, 96, 128, 256)


def check(path, w, h, alpha=255):
    with Image.open(path) as icon:
        assert icon.ico.sizes() == {(s, s) for s in sizes}
        for s in sizes:
            pixels = np.array(icon.ico.getimage((s, s)).convert('RGBA'))
            scale = min(1, s/max(w, h))
            iw, ih = max(1, int(w*scale)), max(1, int(h*scale))
            x, y = (s-iw)//2, (s-ih)//2
            expected = np.zeros((s, s), dtype=np.uint8)
            expected[y:y+ih, x:x+iw] = alpha
            assert np.array_equal(pixels[:, :, 3], expected), (path, s)


opaque, transparent = OUT/'opaque.png', OUT/'alpha.png'
Image.new('RGBA', (512, 384), (70, 130, 190, 255)).save(opaque)
Image.new('RGBA', (512, 512), (70, 130, 190, 128)).save(transparent)
for png, alpha in ((opaque, 255), (transparent, 128)):
    ico = png.with_suffix('.ico')
    subprocess.run([str(DRIVER), str(png), str(ico), 'image'], check=True)
    with Image.open(png) as im:
        check(ico, *im.size, alpha)
    pixels = np.array(Image.open(ico).convert('RGBA'))
    visible = pixels[:, :, 3] > 0
    # WIC's resampling may round translucent RGB by one level.
    assert np.max(np.abs(pixels[:, :, :3][visible].astype(int) - (70, 130, 190))) <= 1

# Isolated legacy cache: do not touch the user's previews during this test.
isolated = OUT/'isolated'
(isolated/'windows').mkdir(parents=True, exist_ok=True)
cache = isolated/'cache/covers-v2'
cache.mkdir(parents=True, exist_ok=True)
worker = isolated/'windows/cover-worker.exe'
shutil.copyfile(WORKER, worker)
snapshots = {}
for n, category in enumerate(('image', 'video', 'audio'), 1):
    stem = cache/('%064x' % n)
    shutil.copyfile(opaque, stem.with_suffix('.png'))
    stem.with_suffix('.kind').write_bytes(category.encode('utf-16-le'))
    stem.with_suffix('.validated').touch()
    subprocess.run([str(DRIVER), str(opaque), str(stem.with_suffix('.ico')), 'rounded'], check=True)
    shutil.copyfile(stem.with_suffix('.ico'), stem.with_suffix('.shell.ico'))
    snapshots[category] = stem.with_suffix('.ico').read_bytes()
    assert Image.open(stem.with_suffix('.ico')).convert('RGBA').getpixel((0, 32))[3] == 0
for _ in range(2):
    subprocess.run([str(worker), '--repair-image-icons'], check=True, timeout=30)
    for n, category in enumerate(('image', 'video', 'audio'), 1):
        stem = cache/('%064x' % n)
        assert stem.with_suffix('.png').read_bytes() == opaque.read_bytes()
        if category == 'image':
            check(stem.with_suffix('.ico'), 512, 384)
            assert stem.with_suffix('.ico').read_bytes() == opaque.with_suffix('.ico').read_bytes()
        else:
            assert stem.with_suffix('.ico').read_bytes() == snapshots[category]
        assert stem.with_suffix('.ico').read_bytes() == stem.with_suffix('.shell.ico').read_bytes()

report = {'sizes': sizes, 'alpha_preserved': True, 'legacy_upgrade': True, 'worker': []}
with tempfile.TemporaryDirectory(prefix='mpv-image-corners-') as directory:
    folder = Path(directory)
    im = Image.new('RGB', (64, 48), (70, 130, 190))
    for version, ext in ((1, 'psd'), (2, 'psb')):
        pixels = im.tobytes()
        (folder/('image.'+ext)).write_bytes(b'8BPS'+struct.pack('>H', version)+bytes(6)
            +struct.pack('>HIIHH', 3, 48, 64, 8, 3)+bytes(8)
            +bytes(4 if version == 1 else 8)+bytes(2)
            +b''.join(pixels[c::3] for c in range(3)))
    im.save(folder/'image.png')
    im.save(folder/'image.tif', compression='raw')
    for source in sorted(folder.iterdir()):
        icon = Path(subprocess.check_output([str(WORKER), '--icon', str(source)], timeout=45).decode())
        with Image.open(icon.with_suffix('.png')) as preview:
            check(icon, *preview.size)
        report['worker'].append(source.suffix)
        if source.suffix == '.psd':
            subprocess.run([str(DRIVER), '--shell', str(source), str(OUT/'shell-icon.png')],
                check=True, timeout=15)
            expected = Image.new('RGBA', (32, 32), 'white')
            expected.alpha_composite(Image.open(icon).ico.getimage((16, 16)).convert('RGBA'), (8, 8))
            actual = np.array(Image.open(OUT/'shell-icon.png').convert('RGB')).astype(int)
            error = np.max(np.abs(actual-np.array(expected.convert('RGB')).astype(int)))
            assert error <= 1, error
            report['shell_pixel_max_error'] = int(error)
(OUT/'report.json').write_text(json.dumps(report, indent=2), encoding='utf-8')
print('PASS all 10 ICO sizes, content alpha/RGB, legacy migration, PSD/PSB/PNG/TIFF worker, installed Shell icon pixels')
