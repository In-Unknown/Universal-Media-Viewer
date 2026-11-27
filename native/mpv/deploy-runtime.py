"""Deploy an exactly verified local runtime, with conservative recoverable rollback.

No processes are stopped. Existing files are backed up; rollback archives added
files instead of deleting them. Later user edits are never silently overwritten.
"""
import argparse, datetime, hashlib, json, os, shutil
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
RECOVERY=ROOT/'.local-recovery/native-presentation'
STATE=RECOVERY/'current.json'
CONFIG=ROOT/'portable_config/mpv.conf'
BLOCK=b'\n# Native complete-scene presentation (managed by native/mpv/deploy-runtime.py).\nviewer-scenes=yes\ngpu-api=d3d11\n'
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def owned(path):
    path.resolve().relative_to(ROOT.resolve())
    return path
def replace(source,target,retire_root=None):
    owned(target);tmp=target.with_name(target.name+'.viewer-new')
    if target.exists() and sha(source)==sha(target):return
    if tmp.exists():raise RuntimeError('An earlier deployment staging file exists: '+str(tmp.relative_to(ROOT)))
    shutil.copy2(source,tmp)
    try:os.replace(tmp,target)
    except PermissionError:
        if retire_root is None or not target.exists():raise
        # Windows can rename a mapped image although it cannot replace/delete
        # it. Keep that exact inode alive for existing processes; never kill them.
        retired=owned(retire_root/target.relative_to(ROOT));retired.parent.mkdir(parents=True,exist_ok=True)
        if retired.exists():raise RuntimeError('Mapped-image recovery path already exists')
        target.rename(retired)
        try:os.replace(tmp,target)
        except Exception:
            retired.rename(target)
            raise
def restore(state):
    backup=owned(ROOT/state['backup']);retired=backup/('retired-'+datetime.datetime.now().strftime('%Y%m%d-%H%M%S'))
    # Validate all paths and hashes before any mutation.
    for item in state['files']:
        dest=owned(ROOT/item['path'])
        if dest.exists() and sha(dest)!=item['installed_sha256']:
            raise RuntimeError('File changed after installation; preserving it: '+item['path'])
        if item['existed'] and sha(owned(backup/item['path']))!=item['previous_sha256']:
            raise RuntimeError('Recovery copy hash mismatch: '+item['path'])
    retired.mkdir(parents=True)
    for item in reversed(state['files']):
        dest=owned(ROOT/item['path']);saved=owned(backup/item['path'])
        if dest.exists():
            archive=owned(retired/item['path']);archive.parent.mkdir(parents=True,exist_ok=True)
            dest.replace(archive)
        if item['existed']:replace(saved,dest)
    if state.get('previous_deployment'):
        previous=json.loads(owned(ROOT/state['previous_deployment']).read_text())
        STATE.write_text(json.dumps(previous,indent=2),encoding='utf8')
    else:
        state['active']=False
        STATE.write_text(json.dumps(state,indent=2),encoding='utf8')
    print('Restored previous runtime and config; replaced files archived in',retired)
def main():
    parser=argparse.ArgumentParser();parser.add_argument('--rollback',action='store_true');parser.add_argument('--upgrade',action='store_true');args=parser.parse_args()
    if args.rollback:
        state=json.loads(STATE.read_text())
        if not state['active']:raise RuntimeError('No active deployment')
        restore(state);return
    previous=json.loads(STATE.read_text()) if STATE.exists() else None
    if previous and previous['active']:
        if not args.upgrade:raise RuntimeError('Already deployed; use --upgrade or rollback first')
        for item in previous['files']:
            dest=owned(ROOT/item['path'])
            if not dest.exists() or sha(dest)!=item['installed_sha256']:
                raise RuntimeError('Active deployment changed; preserving it: '+item['path'])
    elif args.upgrade:
        raise RuntimeError('No active deployment to upgrade')
    runtime=ROOT/'portable_config/cache/native-build/core-scene-build-runtime'
    manifest=json.loads((runtime/'runtime-manifest.json').read_text(encoding='utf-8-sig'))
    verified=json.loads((runtime/'validation.json').read_text())
    required={'test-scene-core','test-scene-color','test-viewer-scenes','test-scene-transitions',
              'test-compositor','test-viewer-ui','test-viewer-ui --scroll-only',
              'test-zoom-cadence','test-info-switch-cadence','test-startup-focus',
              'test-maximized-workarea'}
    if not required.issubset({t['test'] for t in verified['tests']}):raise RuntimeError('Verification suite is incomplete')
    if verified['executable_sha256']!=sha(runtime/'mpv.exe') or verified['manifest_sha256']!=sha(runtime/'runtime-manifest.json'):
        raise RuntimeError('Runtime differs from the completed verification')
    features=set(manifest['features'])
    original=set(json.loads((ROOT/'native/mpv/source-lock.json').read_text(encoding='utf-8-sig'))['production_features'])
    if original-features-{'build-date','libdl'}:raise RuntimeError('A production runtime feature is missing')
    files=manifest['files']
    for item in files:
        name=item['name']
        if Path(name).name!=name or Path(name).suffix.lower() not in ('.dll','.exe'):raise RuntimeError('Unsafe runtime filename')
        if sha(runtime/name)!=item['sha256']:raise RuntimeError('Runtime dependency hash mismatch')
    config=CONFIG.read_bytes()
    if not args.upgrade and b'viewer-scenes=' in config:raise RuntimeError('Native scene setting already exists; preserving config')
    backup=owned(RECOVERY/datetime.datetime.now().strftime('%Y%m%d-%H%M%S'));backup.mkdir(parents=True)
    if args.upgrade:
        if BLOCK.strip() not in config:raise RuntimeError('Active native scene setting changed; preserving config')
        previous_file=backup/'previous-deployment.json'
        previous_file.write_text(json.dumps(previous,indent=2),encoding='utf8')
    else:
        newconfig=backup/'new-mpv.conf';newconfig.write_bytes(config.rstrip(b'\r\n')+BLOCK)
    # DLLs first, executable second, activation config last.
    pairs=[(runtime/x['name'],ROOT/x['name']) for x in files if x['name']!='mpv.exe']
    pairs += [(runtime/'mpv.exe',ROOT/'mpv.exe')]
    if not args.upgrade:pairs.append((newconfig,CONFIG))
    state=dict(active=True,backup=backup.relative_to(ROOT).as_posix(),files=[])
    if args.upgrade:state['previous_deployment']=previous_file.relative_to(ROOT).as_posix()
    for source,dest in pairs:
        rel=dest.relative_to(ROOT).as_posix();saved=owned(backup/rel)
        existed=dest.exists()
        if existed:saved.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(dest,saved)
        state['files'].append(dict(path=rel,existed=existed,installed_sha256=sha(source),
            previous_sha256=sha(saved) if existed else None))
    # Record recovery information before publishing anything.
    (backup/'deployment.json').write_text(json.dumps(state,indent=2),encoding='utf8')
    installed=[]
    try:
        for (source,dest),item in zip(pairs,state['files']):
            replace(source,dest,backup/'mapped-original');installed.append(item)
    except Exception:
        for _,dest in pairs:
            tmp=dest.with_name(dest.name+'.viewer-new')
            if tmp.exists():
                archive=owned(backup/'failed-staging'/dest.relative_to(ROOT));archive.parent.mkdir(parents=True,exist_ok=True)
                owned(tmp).replace(archive)
        state['files']=installed
        if installed:restore(state)
        raise
    STATE.write_text(json.dumps(state,indent=2),encoding='utf8')
    print('Deployed verified runtime; previous files retained at',backup)
    print('Rollback: python native/mpv/deploy-runtime.py --rollback')
if __name__=='__main__':main()
