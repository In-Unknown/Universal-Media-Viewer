"""Exercise the actual Setup dependency page with a tiny pinned HTTP fixture."""
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import zipfile

from player_session import ROOT, Player

sys.path.insert(0, str(ROOT / 'release'))
from build_release import find_iscc

WORKER = ROOT / 'portable_config/windows/ensure-media-tools.ps1'
DEPENDENCIES = ROOT / 'portable_config/scripts/viewer-dependencies.lua'
OUT = ROOT / 'portable_config/cache/media-tools-install-test'
POWERSHELL = Path(os.environ['SystemRoot']) / 'System32/WindowsPowerShell/v1.0/powershell.exe'


def standalone_playback(root):
    import wave
    audio = root / 'test.wav'
    with wave.open(str(audio), 'wb') as w:
        w.setparams((1, 2, 16000, 0, 'NONE', 'not compressed'))
        w.writeframes(bytes(32000))
    config = root / 'config'
    win = config / 'windows'
    win.mkdir(parents=True)
    (config / 'scripts').mkdir()
    (config / 'script-modules').mkdir()
    shutil.copy2(ROOT / 'portable_config/script-modules/viewer-tools.lua', config / 'script-modules')
    shutil.copy2(WORKER.with_name('media-tools.json'), win)
    (win / WORKER.name).write_text("New-Item (Join-Path $PSScriptRoot 'unexpected-download')", encoding='ascii')
    for ready in (False, True):
        if ready:
            (win / 'ffmpeg/bin').mkdir(parents=True)
            for name in ('ffmpeg.exe', 'ffprobe.exe'):
                (win / 'ffmpeg/bin' / name).hardlink_to(WORKER.parent / 'ffmpeg/bin' / name)
        args = ['--config-dir=' + str(config), '--load-scripts=no',
                '--script=' + str(DEPENDENCIES), '--ao=null', str(audio)]
        with Player(root / ('player-' + str(ready)), extra_args=args) as p:
            p.wait(lambda: p.prop('audio-params') and p.prop('user-data/viewer/dependencies'))
            assert p.prop('user-data/viewer/dependencies')['state'] == ('ready' if ready else 'missing')
            assert not (win / 'unexpected-download').exists()
    print('PASS playback without installer in both component states', flush=True)


def installer_test(root):
    bins = {name: os.urandom(128 * 1024) for name in ('ffmpeg.exe', 'ffprobe.exe')}
    mem = io.BytesIO()
    with zipfile.ZipFile(mem, 'w') as z:
        for name, data in bins.items():
            z.writestr('fixture/bin/' + name, data)
        for name in ('README.txt', 'LICENSE'):
            z.writestr('fixture/' + name, 'test')
    payload = mem.getvalue()
    requests = []
    damaged = False

    class Server(BaseHTTPRequestHandler):
        def do_GET(self):
            path = self.path.partition('?')[0]
            requests.append(path)
            if path == '/primary':
                self.send_error(503)
                return
            if path == '/mirror':
                self.send_response(302)
                self.send_header('Location', '/file?signature=private-test-marker')
                self.end_headers()
                return
            data = bytes(len(payload)) if damaged else payload
            self.send_response(200)
            self.send_header('Content-Length', str(len(data)))
            self.end_headers()
            for pos in range(0, len(data), 32768):
                self.wfile.write(data[pos:pos+32768])
                time.sleep(.07)

        def log_message(self, *unused):
            pass

    server = ThreadingHTTPServer(('127.0.0.1', 0), Server)
    with server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        base = 'http://127.0.0.1:' + str(server.server_port)
        win = root / 'portable_config/windows'
        win.mkdir(parents=True)
        shutil.copy2(WORKER, win)
        (win / 'media-tools.json').write_text(json.dumps({
            'version':'test', 'archiveRoot':'fixture', 'archiveBytes':len(payload),
            'archiveSha256':hashlib.sha256(payload).hexdigest(), 'url':base + '/primary',
            'apiAssetUrl':base + '/mirror', 'files':[
                {'name':name, 'bytes':len(data), 'sha256':hashlib.sha256(data).hexdigest()} for name,data in bins.items()
            ]}), encoding='utf-8')
        setup = root / 'fixture.iss'
        setup.write_text(
            f'#define Stage "{root}"\n#define FFmpegSize {len(bins["ffmpeg.exe"])}\n'
            f'#define FFprobeSize {len(bins["ffprobe.exe"])}\n[Setup]\nAppName=UMV dependency regression\nAppVersion=1\n'
            f'DefaultDirName={root / "app"}\nOutputDir={root}\nOutputBaseFilename=fixture\n'
            'PrivilegesRequired=lowest\nSetupLogging=yes\nCreateUninstallRegKey=no\nUsePreviousAppDir=no\n'
            f'#include "{ROOT / "release/installer-media.iss"}"\n', encoding='utf-8-sig')
        comp = subprocess.run([find_iscc(), setup], capture_output=True)
        assert comp.returncode == 0, comp.stdout.decode(errors='replace')[-2400:]

        def install(case, target):
            log = root / (case + '.log')
            run = subprocess.run([root / 'fixture.exe','/VERYSILENT','/SP-','/SUPPRESSMSGBOXES','/NORESTART',
                                  '/DIR=' + str(target), '/LOG=' + str(log)], timeout=45)
            return run.returncode, log.read_text('utf-8-sig', errors='replace')

        target = root / 'app'
        try:
            code, log = install('fresh',target)
            assert code == 0, log[-2300:]
            assert requests == ['/primary','/mirror','/file'], requests
            assert all(v in log for v in ('HTTP/1.', '503', '200', '/primary', '/mirror', '/file', 'SHA-256', '校验通过','MiB/s')), log[-2500:]
            assert 'private-test-marker' not in log
            for name,data in bins.items():
                assert (target / 'portable_config/windows/ffmpeg/bin' / name).read_bytes() == data
            requests.clear()
            code, log = install('repair',target)
            assert code == 0 and not requests and '复用已验证' in log
            uninst = next(target.glob('unins*.exe'))
            subprocess.run([uninst,'/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART'],check=True,timeout=30)
            Player.wait(lambda:not (target / 'portable_config/windows/ffmpeg/bin/ffmpeg.exe').exists())
            requests.clear()
            tool_args = [str(POWERSHELL), '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass',
                         '-File', str(win / WORKER.name), '-InstallDirectory', str(root / 'concurrent')]
            workers = [subprocess.Popen(tool_args, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL) for _ in range(2)]
            assert all(worker.wait(timeout=30) == 0 for worker in workers)
            assert requests == ['/primary','/mirror','/file'], requests
            damaged = True
            code, log = install('bad',root / 'failed-app')
            assert code != 0 and 'SHA-256 不符' in log and '/primary' in log and '/mirror' in log
            assert not (root / 'failed-app').exists()
            print('PASS Setup HTTP 503 fallback, redirected 200, progress, SHA-256 rejection, repair and uninstall', flush=True)
        finally:
            server.shutdown()


if __name__ == '__main__':
    OUT.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=OUT) as tmp:
        root=Path(tmp)
        installer_test(root)
        standalone_playback(root)
