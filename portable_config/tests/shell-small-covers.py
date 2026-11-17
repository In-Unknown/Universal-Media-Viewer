"""Cold queue -> actual Windows small icons, without --ensure/prewarming.

Requires the installed Shell integration and shell-media-probe.exe. Existing
fixtures are produced by shell-covers.py and media-compatibility tests.
"""
from pathlib import Path
import json, os, re, shutil, subprocess, time, uuid
from PIL import Image, ImageChops, ImageStat

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / 'task-records/shell-small-covers' / uuid.uuid4().hex[:8]
OUT.mkdir(parents=True)
CACHE = ROOT / 'portable_config/cache/covers-v2'
PROBE = ROOT / 'portable_config/tests/shell-media-probe.exe'
fixtures = {
    'image.png': ROOT / 'portable_config/cache/media-compatibility/alpha.png',
    'alias.jfif': ROOT / 'portable_config/cache/media-compatibility/progressive.jfif',
    'video.mp4': ROOT / 'task-records/shell-covers/parent/nested/movie.mp4',
    'album.mp3': ROOT / 'task-records/shell-covers/album.mp3',
}
for name, source in fixtures.items():
    shutil.copyfile(source, OUT / name)
subprocess.run(['ffmpeg', '-v', 'error', '-y', '-i', str(OUT/'album.mp3'),
                '-c:a', 'flac', '-c:v', 'copy', str(OUT/'album.flac')], check=True, timeout=15)
fixtures['album.flac'] = OUT/'album.flac'

def probe(name):
    result = subprocess.run([str(PROBE), str(OUT/name), str(OUT/name), 'icon-only'],
                            capture_output=True, check=True, timeout=10)
    text = result.stdout.decode(errors='replace')
    match = re.search(r'shell-location=.*\\([a-f0-9]{64})\.shell\.ico index=0 flags=2', text)
    assert match, text
    return match[1]

keys = {name: probe(name) for name in fixtures}
deadline = time.monotonic()+30
while not all((CACHE/(key+'.ico')).exists() for key in keys.values()):
    assert time.monotonic()<deadline, 'Background cover queue did not complete'
    time.sleep(.1)

report = {}
for name, key in keys.items():
    assert probe(name)==key, 'The Shell icon identity must remain stable'
    icon = Image.open(CACHE/(key+'.ico')).ico.getimage((16,16)).convert('RGBA')
    expected = Image.new('RGBA', (32,32), 'white')
    expected.alpha_composite(icon, (8,8))
    actual = Image.open(OUT/(name+'-icon.bmp')).convert('RGB')
    error = ImageStat.Stat(ImageChops.difference(expected.convert('RGB'), actual)).mean
    assert max(error)<1, (name,error)
    assert (CACHE/(key+'.shell.ico')).read_bytes()==(CACHE/(key+'.ico')).read_bytes()
    report[name] = {'shell_pixels_mean_error':error, 'key':key, 'automatic_cover':True}
(OUT/'report.json').write_text(json.dumps(report,indent=2),encoding='utf-8')
print(json.dumps({'directory':str(OUT),'results':report},indent=2))
