"""One bounded final integration suite; bind evidence to the exact runtime hash."""
import hashlib, json, subprocess, sys, time
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
runtime=ROOT/'portable_config/cache/native-build/core-scene-build-runtime'
report=runtime/'validation.json';results=[]
for test in ('test-scene-core','test-scene-color','test-viewer-scenes',
             'test-scene-transitions','test-compositor','test-viewer-ui','test-viewer-ui --scroll-only',
             'test-zoom-cadence','test-info-switch-cadence','test-startup-focus',
             'test-maximized-workarea'):
    start=time.monotonic()
    name,*args=test.split()
    subprocess.run([sys.executable,'-X','utf8',str(ROOT/'native/mpv'/(name+'.py')),*args],cwd=ROOT,check=True,timeout=120)
    results.append(dict(test=test,seconds=round(time.monotonic()-start,3)))
report.write_text(json.dumps(dict(
    executable_sha256=hashlib.sha256((runtime/'mpv.exe').read_bytes()).hexdigest(),
    manifest_sha256=hashlib.sha256((runtime/'runtime-manifest.json').read_bytes()).hexdigest(),
    tests=results),indent=2),encoding='utf8')
print('PASS validation bound to staged runtime',flush=True)
