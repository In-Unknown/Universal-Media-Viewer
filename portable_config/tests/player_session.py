"""Isolated full-config player; never targets or closes an existing user process."""
import json, os, subprocess, time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


class Player:
    default_executable = ROOT / 'build/runtime/umv.exe'

    def __init__(self, out, geometry='1100x800+6000+0', extra_args=None, isolate_input=False, executable=None):
        self.out = Path(out)
        self.out.mkdir(parents=True, exist_ok=True)
        self.pipe = rf'\\.\pipe\mpv-regression-{os.getpid()}-{time.monotonic_ns()}'
        self.serial = 0
        self.connection = None
        self.startup = subprocess.STARTUPINFO()
        self.startup.dwFlags |= subprocess.STARTF_USESHOWWINDOW
        self.startup.wShowWindow = 0
        self.proc = subprocess.Popen([
            str(executable or self.default_executable), '--config-dir=' + str(ROOT / 'portable_config'),
            '--idle=yes', '--pause=yes', '--autocreate-playlist=no', '--focus-on=never',
            '--geometry=' + geometry, '--script-opts=viewer_lifecycle-allow_idle=yes',
            '--input-ipc-server=' + self.pipe, '--log-file=' + str(self.out / 'player.log'),
        ] + (['--input-vo-keyboard=no', '--input-cursor=no'] if isolate_input else [])
          + (extra_args or []), startupinfo=self.startup, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    def __enter__(self):
        for _ in range(120):
            try:
                self.connection = open(self.pipe, 'r+b', buffering=0)
                return self
            except OSError:
                time.sleep(.05)
        self.close()
        raise AssertionError('IPC startup timeout')

    def cmd(self, *args):
        self.serial += 1
        self.connection.write((json.dumps({'command': args, 'request_id': self.serial}) + '\n').encode())
        while True:
            line = bytearray()
            while not line.endswith(b'\n'):
                byte = self.connection.read(1)
                assert byte, 'player closed IPC'
                line += byte
            response = json.loads(line)
            if response.get('request_id') == self.serial:
                if response['error'] in ('property not found', 'property unavailable'):
                    return None
                assert response['error'] == 'success', response
                return response.get('data')

    def prop(self, name):
        return self.cmd('get_property', name)

    @staticmethod
    def wait(check, timeout=10):
        end = time.monotonic() + timeout
        while time.monotonic() < end:
            result = check()
            if result:
                return result
            time.sleep(.05)
        raise AssertionError('condition timeout')

    def close(self):
        if self.connection:
            try:
                self.cmd('quit')
            except (OSError, AssertionError):
                pass
            self.connection.close()
            self.connection = None
        try:
            self.proc.wait(timeout=4)
        except subprocess.TimeoutExpired:
            self.proc.terminate()
            self.proc.wait(timeout=4)

    def __exit__(self, *args):
        self.close()
