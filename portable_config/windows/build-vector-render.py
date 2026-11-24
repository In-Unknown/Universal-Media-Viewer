"""Build and package the viewport renderer with dependency/license closure."""
import hashlib,json,re,shlex,shutil,subprocess
from pathlib import Path
root=Path(__file__).resolve().parent;tc=Path('C:/msys64/mingw64');out=root/'vector-runtime';out.mkdir(exist_ok=True)
flags=subprocess.check_output([str(tc/'bin/pkg-config.exe'),'--cflags','--libs','librsvg-2.0','mupdf'],text=True)
r=subprocess.run([str(tc/'bin/g++.exe'),'-std=c++17','-O2','-municode',str(root/'viewer-vector-render.cpp'),'-o',str(out/'viewer-vector-render.exe')]+shlex.split(flags),capture_output=True)
(root.parent/'cache/runtime/format-expansion/vector-build.log').write_bytes(r.stdout+r.stderr)
if r.returncode:raise SystemExit('Vector renderer compilation failed')
queue=[out/'viewer-vector-render.exe'];seen=set();packages=set()
while queue:
    binary=queue.pop();r=subprocess.run([str(tc/'bin/objdump.exe'),'-p',str(binary)],capture_output=True,text=True)
    for name in re.findall(r'DLL Name:\s+(\S+)',r.stdout):
        src=tc/'bin'/name
        if name.lower() in seen or not src.is_file():continue
        seen.add(name.lower());dst=out/name;shutil.copy2(src,dst);queue.append(dst)
        p=subprocess.run(['C:/msys64/usr/bin/pacman.exe','-Qqo','/mingw64/bin/'+name],capture_output=True,text=True)
        if p.returncode==0:packages.add(p.stdout.strip())
for package in packages:
    p=subprocess.run(['C:/msys64/usr/bin/pacman.exe','-Qlq',package],capture_output=True,text=True)
    for line in p.stdout.splitlines():
        if '/share/licenses/' in line and not line.endswith('/'):
            src=Path('C:/msys64')/line.lstrip('/')
            if src.is_file():
                dst=out/'licenses'/package/src.name;dst.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(src,dst)
files=[dict(name=p.name,bytes=p.stat().st_size,sha256=hashlib.sha256(p.read_bytes()).hexdigest()) for p in out.iterdir() if p.is_file() and p.suffix in ['.exe','.dll']]
(out/'runtime.json').write_text(json.dumps(dict(packages=sorted(packages),files=files),indent=2))
print(json.dumps(dict(runtime_files=len(files),license_packages=len(packages))))
