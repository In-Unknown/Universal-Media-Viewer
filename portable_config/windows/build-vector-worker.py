"""Build the SVG tile worker in its isolated runtime (no shared DLL replacement)."""
import hashlib,json,re,shlex,shutil,subprocess,uuid
from pathlib import Path
root=Path(__file__).resolve().parent;tc=Path('C:/msys64/mingw64');out=root/'vector-runtime';out.mkdir(exist_ok=True)
(out/'fonts.conf').write_text('''<?xml version="1.0"?>
<!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
<fontconfig><dir>WINDOWSFONTDIR</dir><cachedir prefix="xdg">fontconfig</cachedir>
<alias><family>sans-serif</family><prefer><family>Arial</family></prefer></alias>
<alias><family>serif</family><prefer><family>Times New Roman</family></prefer></alias>
<alias><family>monospace</family><prefer><family>Consolas</family></prefer></alias>
</fontconfig>''')
log=root.parent/'cache/runtime/format-expansion/vector-worker-build.log';log.parent.mkdir(parents=True,exist_ok=True)
flags=subprocess.check_output([str(tc/'bin/pkg-config.exe'),'--cflags','--libs','librsvg-2.0','OpenEXR','lcms2','libtiff-4','mupdf'],text=True)
target=out/'viewer-vector-worker.exe';nextfile=out/'viewer-vector-worker-next.exe'
r=subprocess.run([str(tc/'bin/g++.exe'),'-std=c++17','-O3','-municode','-pthread','-DVIEWER_VECTOR',str(root/'viewer-large-image.cpp'),'-o',str(nextfile)]+shlex.split(flags)+['-lws2_32','-lbcrypt','-lole32','-luuid','-lwindowscodecs','-lshell32','-lshlwapi'],capture_output=True)
log.write_bytes(r.stdout+r.stderr)
if r.returncode:raise SystemExit('Vector worker compilation failed; diagnostics retained locally')
if target.exists():target.rename(out/('retired-'+uuid.uuid4().hex+'.exe'))
nextfile.rename(target)
for p in out.glob('retired-*.exe'):
    try:p.unlink()
    except OSError:pass
queue=[target];seen=set();packages={'mingw-w64-x86_64-mupdf'}
while queue:
    binary=queue.pop();r=subprocess.run([str(tc/'bin/objdump.exe'),'-p',str(binary)],capture_output=True,text=True)
    for name in re.findall(r'DLL Name:\s+(\S+)',r.stdout):
        src=tc/'bin'/name
        if name.lower() in seen or not src.is_file():continue
        seen.add(name.lower());dst=out/name
        if not dst.exists() or src.read_bytes()!=dst.read_bytes():shutil.copy2(src,dst)
        queue.append(dst)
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
(out/'worker-runtime.json').write_text(json.dumps(dict(packages=sorted(packages),files=files),indent=2))
print(json.dumps(dict(runtime_files=len(files),license_packages=len(packages))))
