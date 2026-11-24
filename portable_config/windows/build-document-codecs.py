"""Package document readers and their licenses; no runtime toolchain dependency."""
import base64, hashlib, io, json, os, re, shutil, subprocess, zipfile
from pathlib import Path
import requests
root=Path(__file__).resolve().parent
tc=Path('C:/msys64/mingw64');out=root/'document-codecs';out.mkdir(exist_ok=True)
cache=root.parent/'cache/runtime/format-expansion';cache.mkdir(parents=True,exist_ok=True)
def run(args,name,**kw):
    p=subprocess.run([str(x) for x in args],capture_output=True,**kw)
    (cache/(name+'.log')).write_bytes(p.stdout+p.stderr)
    if p.returncode:raise RuntimeError(name+' failed; diagnostics retained locally')
run([tc/'bin/g++.exe','-std=c++17','-O2','-municode',root/'viewer-document-codecs.cpp','-o',out/'viewer-document-codecs.exe'],'document-build')
queue=[out/'viewer-document-codecs.exe'];seen=set();packages={'mingw-w64-x86_64-imagemagick','mingw-w64-x86_64-ghostscript'}
for name in ['magick.exe','gswin64c.exe','gsdll64.dll']:
    src=tc/'bin'/name
    if src.exists():shutil.copy2(src,out/name);queue.append(out/name)
coders=out/'coders';coders.mkdir(exist_ok=True)
module=next((tc/'lib').glob('ImageMagick-*/modules-Q16HDRI/coders'))
for name in ['tiff','png','pnm','fax','wmf','emf','bmp','jpeg','meta']:
    for src in module.glob(name+'.*'):
        if src.suffix in ['.dll','.la']:shutil.copy2(src,coders/src.name)
        if src.suffix=='.dll':queue.append(coders/src.name)
while queue:
    binary=queue.pop();p=subprocess.run([str(tc/'bin/objdump.exe'),'-p',str(binary)],capture_output=True,text=True)
    for name in re.findall(r'DLL Name:\s+(\S+)',p.stdout):
        src=tc/'bin'/name
        if name.lower() in seen or not src.is_file():continue
        seen.add(name.lower());shutil.copy2(src,out/name);queue.append(out/name)
        r=subprocess.run(['C:/msys64/usr/bin/pacman.exe','-Qqo','/mingw64/bin/'+name],capture_output=True,text=True)
        if r.returncode==0:packages.add(r.stdout.strip())
shutil.copytree(tc/'etc/ImageMagick-7',out/'config',dirs_exist_ok=True)
(out/'config/policy.xml').write_text('''<policymap>
<policy domain="resource" name="width" value="16KP"/>
<policy domain="resource" name="height" value="32KP"/>
<policy domain="resource" name="memory" value="256MiB"/>
<policy domain="resource" name="map" value="512MiB"/>
<policy domain="resource" name="disk" value="1GiB"/>
<policy domain="resource" name="thread" value="2"/>
<policy domain="delegate" rights="none" pattern="*"/>
<policy domain="filter" rights="none" pattern="*"/>
<policy domain="coder" rights="none" pattern="{HTTP,HTTPS,FTP,URL,MSL,MVG}"/>
</policymap>''')
gs=next((tc/'share/ghostscript').iterdir());shutil.copytree(gs,out/'ghostscript',dirs_exist_ok=True)
for package in packages:
    p=subprocess.run(['C:/msys64/usr/bin/pacman.exe','-Qlq',package],capture_output=True,text=True)
    for line in p.stdout.splitlines():
        if '/share/licenses/' in line and not line.endswith('/'):
            src=Path('C:/msys64')/line.lstrip('/')
            if src.is_file():
                dst=out/'licenses'/package/src.name;dst.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(src,dst)
files=[dict(name=str(p.relative_to(out)).replace('\\','/'),bytes=p.stat().st_size,sha256=hashlib.sha256(p.read_bytes()).hexdigest()) for p in out.rglob('*') if p.is_file() and p.name!='runtime.json']
(out/'runtime.json').write_text(json.dumps(dict(packages=sorted(packages),files=files),indent=2))
print(json.dumps(dict(runtime_files=len(files),runtime_bytes=sum(p['bytes'] for p in files))))
