"""Retain SRV3/YTT support in the native runtime; Cargo.lock pins crate inputs."""
import argparse, hashlib, json, os, subprocess, tarfile
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def main():
    parser=argparse.ArgumentParser();parser.add_argument('--msys2',default='C:/msys64')
    msys=Path(parser.parse_args().msys2);lockfile=ROOT/'native/mpv/subtitle-lock.json'
    lock=json.loads(lockfile.read_text());root=ROOT/'portable_config/cache/native-build'
    prefix=root/'deps';marker=prefix/'subrandr-manifest.json'
    if marker.exists():
        old=json.loads(marker.read_text())
        if old.get('recipe_sha256')==sha(Path(__file__)) and old['lock_sha256']==sha(lockfile) and all((prefix/f).exists() and sha(prefix/f)==v for f,v in old['files'].items()):return
    env=os.environ.copy();env['PATH']=str(msys/'mingw64/bin')+';'+str(msys/'usr/bin')+';'+env['PATH']
    package=subprocess.check_output([str(msys/'usr/bin/pacman.exe'),'-Q','mingw-w64-x86_64-rust'],text=True).split()[1]
    if package!=lock['rust_package']:raise RuntimeError('Rust package differs from subtitle-lock.json')
    archive=root/'subrandr.tar.gz';source=root/('subrandr-'+lock['tag'].lstrip('v'))
    # Cargo forwards these arguments without shell quoting, including paths with spaces.
    cargo_home = Path(env.get('CARGO_HOME') or Path.home()/'.cargo').resolve()
    flags = ['-L', 'native='+str(msys/'mingw64/lib')]
    for directory, relative in ((cargo_home, 'cargo'), (source, 'subrandr')):
        for spelling in dict.fromkeys((str(directory), directory.as_posix())):
            flags.append(f'--remap-path-prefix={spelling}={relative}')
    env.pop('RUSTFLAGS', None)
    env['CARGO_ENCODED_RUSTFLAGS'] = '\x1f'.join(flags)
    if not archive.exists():
        subprocess.run(['curl.exe','--fail','-L','--connect-timeout','10','--max-time','60',
            lock['repository'].replace('https://github.com/','https://codeload.github.com/')+'/tar.gz/refs/tags/'+lock['tag'],
            '-o',str(archive),'--silent','--show-error'],check=True)
    if sha(archive)!=lock['archive_sha256']:raise RuntimeError('Subtitle archive hash mismatch')
    if not source.exists():
        with tarfile.open(archive) as tar:
            for member in tar.getmembers():
                if Path(member.name).parts[0]!=source.name or not (member.isfile() or member.isdir()):raise RuntimeError('Unexpected archive member')
                (root/member.name).resolve().relative_to(root.resolve())
            tar.extractall(root,filter='data')
    subprocess.run([str(msys/'mingw64/bin/cargo.exe'),'run','--locked','-p','xtask','--',
        'install','--prefix',str(prefix),'--','--locked'],cwd=source,env=env,check=True)
    files={p.relative_to(prefix).as_posix():sha(p) for p in prefix.rglob('*')
           if p.is_file() and p!=marker and ('subrandr' in p.parts or 'subrandr' in p.name)}
    if not files:raise RuntimeError('Subtitle installation produced no files')
    marker.write_text(json.dumps(dict(tag=lock['tag'],lock_sha256=sha(lockfile),recipe_sha256=sha(Path(__file__)),
        archive_sha256=lock['archive_sha256'],cargo_lock_sha256=sha(source/'Cargo.lock'),files=files),indent=2),encoding='utf8')
if __name__=='__main__':main()
