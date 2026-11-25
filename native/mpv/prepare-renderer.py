"""Build the pinned rendering dependency locally, never into the system prefix."""
import argparse, hashlib, json, os, subprocess, tarfile
from pathlib import Path

ROOT=Path(__file__).resolve().parents[2]
def sha(p): return hashlib.sha256(p.read_bytes()).hexdigest()
def main():
    parser=argparse.ArgumentParser();parser.add_argument('--msys2',default='C:/msys64')
    args=parser.parse_args();msys=Path(args.msys2)
    lockfile=ROOT/'native/mpv/renderer-lock.json'
    lock=json.loads(lockfile.read_text()); root=ROOT/'portable_config/cache/native-build'
    prefix=root/'deps'; marker=prefix/'renderer-manifest.json'
    if marker.exists():
        old=json.loads(marker.read_text())
        if old['lock_sha256']==sha(lockfile) and all((prefix/f).exists() and sha(prefix/f)==v for f,v in old['files'].items()):
            print('Pinned libplacebo already built:',lock['version']);return
    env=os.environ.copy();env['PATH']=str(msys/'mingw64/bin')+';'+str(msys/'usr/bin')+';'+env['PATH']
    env.update(CC='gcc',CXX='g++')
    result=subprocess.check_output([str(msys/'usr/bin/pacman.exe'),'-Q',*lock['python_packages']],env=env,text=True)
    installed=dict(line.split(maxsplit=1) for line in result.splitlines())
    if installed!=lock['python_packages']:raise RuntimeError('Renderer generator versions differ from renderer-lock.json')
    archive=root/'libplacebo-pinned.tar.gz';source=root/('libplacebo-'+lock['commit'])
    if not archive.exists():
        subprocess.run(['curl.exe','--fail','-L','--connect-timeout','10','--max-time','60',
            lock['repository'].replace('https://github.com/','https://codeload.github.com/')+'/tar.gz/'+lock['commit'],
            '-o',str(archive),'--silent','--show-error'],check=True)
    if sha(archive)!=lock['archive_sha256']:raise RuntimeError('Renderer archive hash mismatch')
    if not source.exists():
        with tarfile.open(archive) as tar:
            for member in tar.getmembers():
                if Path(member.name).parts[0]!=source.name or not (member.isfile() or member.isdir()):
                    raise RuntimeError('Unexpected archive member')
                (root/member.name).resolve().relative_to(root.resolve())
            tar.extractall(root,filter='data')
    meson=str(msys/'mingw64/bin/meson.exe');build=root/'placebo-build'
    command=[meson,'setup']+(['--reconfigure'] if (build/'build.ninja').exists() else [])
    # The registry and headers must come from the SAME SDK. A separately
    # installed Vulkan SDK can otherwise supply newer XML than MinGW headers.
    subprocess.run(command+[str(build),str(source),'--prefix='+str(prefix),
        '-Dvulkan-registry='+str(msys/'mingw64/share/vulkan/registry/vk.xml'),*lock['options']],env=env,check=True)
    subprocess.run([meson,'compile','-C',str(build),'-j','8'],env=env,check=True)
    subprocess.run([meson,'install','-C',str(build)],env=env,check=True)
    files={p.relative_to(prefix).as_posix():sha(p) for p in prefix.rglob('*') if p.is_file() and p!=marker}
    marker.write_text(json.dumps(dict(commit=lock['commit'],version=lock['version'],lock_sha256=sha(lockfile),
        archive_sha256=lock['archive_sha256'],files=files),indent=2),encoding='utf8')
    print('Built pinned libplacebo:',lock['version'])
if __name__=='__main__':main()
