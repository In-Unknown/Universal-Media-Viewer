"""Build and replace the local portable installation from the source checkout."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import zipfile
import release_cleanup

ROOT = Path(__file__).resolve().parents[1]
APPS = Path('C:/Apps').resolve()
STATE = ROOT / 'release/local-deployment.json'
PS = Path(os.environ['SystemRoot']) / 'System32/WindowsPowerShell/v1.0/powershell.exe'


def windows_environment():
    environment = os.environ.copy()
    environment['PSModulePath'] = ';'.join((
        str(PS.parent / 'Modules'),
        str(Path(os.environ['ProgramFiles']) / 'WindowsPowerShell/Modules'),
    ))
    return environment


def powershell(script, *args):
    subprocess.run([str(PS), '-NoProfile', '-NonInteractive', '-ExecutionPolicy',
                    'Bypass', '-File', str(script), *args], check=True, cwd=ROOT, env=windows_environment())


def command(code):
    subprocess.run([str(PS), '-NoProfile', '-NonInteractive', '-Command', code],
                   check=True, cwd=ROOT, env=windows_environment())


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--version', default=(ROOT/'release/VERSION').read_text().strip())
    parser.add_argument('--existing-package', action='store_true', help='Deploy an already built, verified package')
    parser.add_argument('--output', type=Path, default=ROOT / 'release/dist', help='Release package directory')
    args = parser.parse_args()
    import re
    if not re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+(?:beta|alpha|gamma|-[A-Za-z0-9.-]+)?', args.version):
        raise ValueError('Invalid version')
    target = APPS / ('umv-' + args.version)
    if target.resolve().parent != APPS or release_cleanup.linked(target):
        raise ValueError('Deployment target must be a direct, unlinked child of C:/Apps')
    if not args.existing_package:
        subprocess.run([sys.executable, str(ROOT / 'release/build_release.py'),
                        '--version', args.version, '--output', str(args.output.resolve()), '--force'], check=True, cwd=ROOT, env=windows_environment())
    archive = args.output.resolve() / f'umv-{args.version}-windows-x64-portable.zip'
    sums = (archive.parent / 'SHA256SUMS.txt').read_text().splitlines()
    expected = next(line.split()[0] for line in sums if line.split()[-1] == archive.name)
    with archive.open('rb') as source:
        if hashlib.file_digest(source, 'sha256').hexdigest() != expected:
            raise ValueError('Portable archive checksum mismatch')
    previous = Path(json.loads(STATE.read_text())['runtime']) if STATE.exists() else target
    if previous.resolve().parent != APPS or not previous.name.startswith('umv-'):
        raise ValueError('Unexpected previous installation path')
    if release_cleanup.linked(previous):
        raise ValueError('Linked previous installation')
    pending = STATE.with_suffix('.pending.json')
    intent = {'runtime': str(target), 'version': args.version, 'archive_sha256': expected}
    recovering = (pending.is_file() and json.loads(pending.read_text()) == intent and
                  (target/'RELEASE-MANIFEST.json').is_file())
    if not recovering and target.exists() and target != previous and any(target.iterdir()):
        raise ValueError('Target already contains another installation')
    with tempfile.TemporaryDirectory(prefix='umv-deploy-', dir=APPS) as folder:
        staged = Path(folder) / 'payload'
        staged.mkdir()
        with zipfile.ZipFile(archive) as package:
            prefix = 'umv-' + args.version + '/'
            for item in package.infolist():
                if item.is_dir():
                    continue
                if not item.filename.startswith(prefix):
                    raise ValueError('Unexpected archive root')
                relative = Path(item.filename[len(prefix):])
                destination = staged / relative
                if not destination.resolve().is_relative_to(staged.resolve()):
                    raise ValueError('Archive path escapes staging')
                destination.parent.mkdir(parents=True, exist_ok=True)
                with package.open(item) as source, destination.open('wb') as output:
                    shutil.copyfileobj(source, output)
        manifest = json.loads((staged / 'RELEASE-MANIFEST.json').read_text())
        for name, entry in manifest['files'].items():
            with (staged / name).open('rb') as source:
                if hashlib.file_digest(source, 'sha256').hexdigest() != entry['sha256']:
                    raise ValueError('Extracted runtime hash mismatch')
        if recovering:
            if (staged/'RELEASE-MANIFEST.json').read_bytes() != (target/'RELEASE-MANIFEST.json').read_bytes():
                raise ValueError('Interrupted deployment belongs to a different package')
            for name, entry in manifest['files'].items():
                with (target/name).open('rb') as stream:
                    if hashlib.file_digest(stream, 'sha256').hexdigest() != entry['sha256']:
                        raise ValueError('Interrupted deployment contains different files')
            initialize(target)
            finish(target, intent, pending, archive)
            return
        windows = previous / 'portable_config/windows'
        if previous.exists():
            if not (previous / 'RELEASE-MANIFEST.json').is_file():
                raise ValueError('Refusing to clear an unmanaged directory')
            powershell(windows / 'install-association-guard.ps1', '-Disable')
            powershell(windows / 'uninstall-runtime.ps1')
            powershell(windows / 'install-media-source.ps1', '-Restore')
            powershell(windows / 'install-shell.ps1', '-Restore')
        try:
            command('$s=[Diagnostics.Process]::GetCurrentProcess().SessionId; '
                    'Get-Process explorer -ErrorAction SilentlyContinue | Where-Object {$_.SessionId -eq $s} | Stop-Process -Force')
            if previous.exists():
                for path in previous.rglob('*'):
                    if release_cleanup.linked(path):
                        raise ValueError('Refusing to delete a runtime containing links')
                shutil.rmtree(previous)
            if target.exists():
                target.rmdir()
            release_cleanup.write_json(pending, intent)
            shutil.move(str(staged), target)
            initialize(target)
        finally:
            command('Start-Process -FilePath (Join-Path $env:SystemRoot "explorer.exe") -WindowStyle Hidden')
    finish(target, intent, pending, archive)


def initialize(target):
    windows = target / 'portable_config/windows'
    powershell(windows / 'install-shell.ps1')
    powershell(windows / 'install-media-source.ps1')
    powershell(windows / 'install-association-guard.ps1')


def finish(target, intent, pending, archive):
    subprocess.Popen([str(target / 'umv.exe'), '--idle=yes', '--force-window=yes'], cwd=target)
    release_cleanup.write_json(STATE, intent)
    release_cleanup.write_json(target / 'LOCAL-DEPLOYMENT.json', {'path': str(STATE)})
    pending.unlink(missing_ok=True)
    print('Deployed and initialized', target)
    release_cleanup.cleanup(archive.parent, intent['version'], STATE)


if __name__ == '__main__':
    main()
