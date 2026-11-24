"""Experimental vector backend oracle; not a viewer integration test."""
import json,subprocess
from pathlib import Path
from PIL import Image
from player_session import ROOT
out=ROOT/'portable_config/cache/runtime/vector-region-test';out.mkdir(parents=True,exist_ok=True)
source=out/'fixture.svg';exe=ROOT/'portable_config/windows/vector-runtime/viewer-vector-render.exe'
source.write_text('<svg xmlns="http://www.w3.org/2000/svg" width="100" height="100"><rect width="100" height="100" fill="white"/><rect x="50" width="0.01" height="100" fill="black"/></svg>')
def run(*args):return subprocess.run([str(exe),*map(str,args)],capture_output=True,timeout=30)
assert run('--info',source).returncode==0
result=run('--region',source,49.99,49.99,.03,.03,600,600,out/'detail.png')
assert result.returncode==0
im=Image.open(out/'detail.png').convert('RGB')
assert im.getpixel((100,300))==(255,255,255)
assert im.getpixel((300,300))==(0,0,0)
assert im.getpixel((500,300))==(255,255,255)
assert run('--region',source,49.9999,49.9999,.0003,.0003,600,600,out/'overflow.png').returncode!=0
assert run('--region',source,0,0,0,1,600,600,out/'invalid.png').returncode!=0
print(json.dumps(dict(region_detail=True,precision_overflow_rejected=True,invalid_bounds_rejected=True,
    viewer_integration=False)))
