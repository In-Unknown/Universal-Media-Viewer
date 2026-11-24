"""Build an isolated portable runtime; do not replace the image worker's DLLs."""
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess

root=Path(__file__).resolve().parent
toolchain=Path('C:/msys64/mingw64')
out=root/'image-codecs';out.mkdir(exist_ok=True)
build=subprocess.run([str(toolchain/'bin/g++.exe'),'-std=c++17','-O2','-municode',
    str(root/'viewer-image-codecs.cpp'),'-o',str(out/'viewer-image-codecs.exe'),'-lfreeimage','-llcms2'],capture_output=True)
(root.parent/'cache/runtime/format-expansion/build.log').write_bytes(build.stdout+build.stderr)
if build.returncode:raise SystemExit('Image codec compilation failed; diagnostics retained locally')
queue=[out/'viewer-image-codecs.exe'];seen=set()
while queue:
    binary=queue.pop()
    result=subprocess.run([str(toolchain/'bin/objdump.exe'),'-p',str(binary)],capture_output=True,text=True)
    for name in re.findall(r'DLL Name:\s+(\S+)',result.stdout):
        source=toolchain/'bin'/name
        if name.lower() in seen or not source.is_file():continue
        seen.add(name.lower());target=out/name;shutil.copy2(source,target);queue.append(target)
licenses=out/'licenses';licenses.mkdir(exist_ok=True)
# Package ownership identifies the exact runtime license closure.
packages=set()
for name in seen:
    result=subprocess.run(['C:/msys64/usr/bin/pacman.exe','-Qqo','/mingw64/bin/'+name],capture_output=True,text=True)
    if result.returncode==0:packages.add(result.stdout.strip())
for package in packages:
    result=subprocess.run(['C:/msys64/usr/bin/pacman.exe','-Qlq',package],capture_output=True,text=True)
    for line in result.stdout.splitlines():
        if '/share/licenses/' not in line or line.endswith('/'):continue
        source=Path('C:/msys64')/line.lstrip('/')
        if source.is_file():
            target=licenses/package/source.name;target.parent.mkdir(exist_ok=True);shutil.copy2(source,target)
files=[]
for file in sorted(out.glob('*')):
    if file.is_file() and file.name!='runtime.json':files.append(dict(name=file.name,bytes=file.stat().st_size,sha256=hashlib.sha256(file.read_bytes()).hexdigest()))
(out/'runtime.json').write_text(json.dumps(dict(source='https://packages.msys2.org/package/mingw-w64-x86_64-freeimage',
    packages=sorted(packages),files=files),indent=2),encoding='utf8')
print(json.dumps(dict(runtime_files=len(files),license_packages=len(packages))))
