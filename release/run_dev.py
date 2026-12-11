"""Run source Lua/SVG/config with an existing core, without building or deploying."""
from __future__ import annotations
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('files', nargs='*', help='Optional media files to open')
    parser.add_argument('--preview-update', action='store_true', help='Show an inert update button for UI review')
    parser.add_argument('--executable', type=Path, default=ROOT / 'build/runtime/umv.exe', help='Existing core executable')
    parser.add_argument('--ipc', help='Optional development IPC pipe')
    parser.add_argument('--log-file', type=Path, help='Optional development log')
    parser.add_argument('--mpv-arg', action='append', default=[], help='Additional player option; use --mpv-arg=--option=value')
    parser.add_argument('--wait', action='store_true', help='Keep the terminal attached until the development window closes')
    args = parser.parse_args()
    executable = args.executable.resolve()
    if not executable.is_file():
        parser.error('No compiled core exists. Build it once with native/mpv/build-core.ps1, then pass --executable build/native/core-scene-build-runtime/mpv.exe.')
    environment = os.environ.copy()
    environment['UMV_DEV_MODE'] = '1'
    menu_state = ROOT / 'build/menu-development.json'
    if menu_state.is_file():
        state = json.loads(menu_state.read_text(encoding='utf-8'))
        source = ROOT / 'portable_config/script-modules/viewer-menu-raster.c'
        if state['source_sha256'] != hashlib.sha256(source.read_bytes()).hexdigest():
            parser.error('Menu native source changed; run python native/menu/build.py first.')
        menu_dll = (ROOT / state['dll']).resolve()
        if not menu_dll.is_relative_to(ROOT / 'build') or not menu_dll.is_file():
            parser.error('Invalid development menu build; run python native/menu/build.py.')
        environment['UMV_MENU_DLL'] = str(menu_dll)
    environment['UMV_DEV_UPDATE_PREVIEW'] = '1' if args.preview_update else '0'
    command = [str(executable), '--config-dir=' + str(ROOT / 'portable_config'),
               '--idle=yes', '--force-window=yes', '--script-opts-append=viewer_lifecycle-allow_idle=yes']
    if args.ipc:
        command.append('--input-ipc-server=' + args.ipc)
    if args.log_file:
        args.log_file.parent.mkdir(parents=True, exist_ok=True)
        command.append('--log-file=' + str(args.log_file.resolve()))
    command.extend(args.mpv_arg)
    # Keep options separate from media names that happen to begin with a dash.
    media = [name if '://' in name else str(Path(name).expanduser().resolve()) for name in args.files]
    command.extend(['--', *media])
    process = subprocess.Popen(command, cwd=ROOT, env=environment,
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    print('UMV development window PID:', process.pid, flush=True)
    print('UI source:', ROOT / 'portable_config', flush=True)
    print('Restart the development window after editing Lua/SVG/config. No build or deployment was performed.', flush=True)
    if args.wait:
        try:
            return process.wait()
        except KeyboardInterrupt:
            if process.poll() is None:
                process.terminate()
            return process.wait()
    return 0


if __name__ == '__main__':
    sys.exit(main())
