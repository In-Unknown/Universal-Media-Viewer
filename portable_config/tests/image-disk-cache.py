"""Build/run storage regression in a fresh isolated cache; no user cache edits."""
import os
from pathlib import Path
import subprocess
import uuid

root = Path(__file__).resolve().parents[2]
out = root/'portable_config/cache/runtime/image-disk-unit'/uuid.uuid4().hex
binary = out/'windows/storage-test.exe'
binary.parent.mkdir(parents=True)
subprocess.run(['C:/msys64/mingw64/bin/g++.exe', '-std=c++17', '-O3', '-municode', '-pthread',
    '-IC:/msys64/mingw64/include/OpenEXR', '-IC:/msys64/mingw64/include/Imath',
    str(Path(__file__).with_suffix('.cpp')), '-o', str(binary),
    '-lOpenEXR', '-lImath', '-ltiff', '-llcms2', '-lws2_32', '-lbcrypt',
    '-lole32', '-luuid', '-lwindowscodecs', '-lshell32', '-lshlwapi'], check=True)
env = dict(os.environ);env['PATH'] = str(root/'portable_config/windows')+os.pathsep+env['PATH']
subprocess.run([str(binary), str(out/'fixtures')], env=env, check=True, timeout=30)
