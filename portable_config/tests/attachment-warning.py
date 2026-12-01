"""Open synthetic Internet-zone media through Windows Shell and detect its warning."""
import argparse
import ctypes as c
from ctypes import wintypes as w
from pathlib import Path
import tempfile
import threading
import time
import winreg
import subprocess
import wave
from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
POLICY = r'Software\Microsoft\Windows\CurrentVersion\Policies\Associations'
USER = c.WinDLL('user32', use_last_error=True)
SHELL = c.WinDLL('shell32', use_last_error=True)
KERNEL = c.WinDLL('kernel32', use_last_error=True)
USER.IsWindowVisible.argtypes = [w.HWND]
USER.GetWindowTextLengthW.argtypes = [w.HWND]
USER.GetWindowTextW.argtypes = [w.HWND, w.LPWSTR, c.c_int]
USER.PostMessageW.argtypes = [w.HWND, w.UINT, w.WPARAM, w.LPARAM]
KERNEL.TerminateProcess.argtypes = [w.HANDLE, w.UINT]
KERNEL.CloseHandle.argtypes = [w.HANDLE]
CALLBACK = c.WINFUNCTYPE(w.BOOL, w.HWND, w.LPARAM)
USER.EnumWindows.argtypes = [CALLBACK, w.LPARAM]


class ExecuteInfo(c.Structure):
    _fields_ = [('cbSize', w.DWORD), ('fMask', w.ULONG), ('hwnd', w.HWND),
                ('lpVerb', w.LPCWSTR), ('lpFile', w.LPCWSTR), ('lpParameters', w.LPCWSTR),
                ('lpDirectory', w.LPCWSTR), ('nShow', c.c_int), ('hInstApp', w.HINSTANCE),
                ('lpIDList', c.c_void_p), ('lpClass', w.LPCWSTR), ('hkeyClass', w.HKEY),
                ('dwHotKey', w.DWORD), ('hIcon', w.HANDLE), ('hProcess', w.HANDLE)]


SHELL.ShellExecuteExW.argtypes = [c.POINTER(ExecuteInfo)]
SHELL.ShellExecuteExW.restype = w.BOOL


def warnings():
    found = set()
    @CALLBACK
    def visit(hwnd, _):
        if USER.IsWindowVisible(hwnd):
            text = c.create_unicode_buffer(USER.GetWindowTextLengthW(hwnd) + 1)
            USER.GetWindowTextW(hwnd, text, len(text))
            if '安全警告' in text.value or 'Security Warning' in text.value:
                found.add(hwnd)
        return True
    USER.EnumWindows(visit, 0)
    return found


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--trial-low-risk', action='store_true')
    parser.add_argument('--extension', choices=('jpg', 'mp4', 'wav', 'ts', 'umvwarningtest'), default='jpg')
    parser.add_argument('--explorer', action='store_true')
    args = parser.parse_args()
    prior = None
    if args.trial_low_risk:
        with winreg.CreateKey(winreg.HKEY_CURRENT_USER, POLICY) as key:
            try:
                prior = winreg.QueryValueEx(key, 'LowRiskFileTypes')
            except FileNotFoundError:
                pass
            value = (prior[0] + ';' if prior else '') + '.' + args.extension
            winreg.SetValueEx(key, 'LowRiskFileTypes', 0, winreg.REG_SZ, value)
    try:
        cache = ROOT / 'portable_config/cache/runtime'
        cache.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(prefix='warning-smoke-', dir=cache) as folder:
            picture = Path(folder) / ('synthetic.' + args.extension)
            if args.extension in ('jpg', 'umvwarningtest'):
                Image.new('RGB', (32, 24), (32, 64, 96)).save(picture, format='JPEG')
            elif args.extension == 'wav':
                with wave.open(str(picture), 'wb') as output:
                    output.setparams((1, 2, 8000, 0, 'NONE', 'not compressed'))
                    output.writeframes(b'\0' * 8000)
            else:
                ffmpeg = ROOT / 'portable_config/windows/ffmpeg/bin/ffmpeg.exe'
                subprocess.run([str(ffmpeg), '-v', 'error', '-f', 'lavfi', '-i',
                                'color=c=blue:s=32x24:r=10', '-t', '1', '-c:v', 'libx264',
                                '-pix_fmt', 'yuv420p', str(picture)], check=True, capture_output=True)
            Path(str(picture) + ':Zone.Identifier').write_text('[ZoneTransfer]\r\nZoneId=3\r\n', encoding='ascii')
            info = ExecuteInfo()
            info.cbSize = c.sizeof(info)
            info.fMask = 0x40  # SEE_MASK_NOCLOSEPROCESS, with normal Shell security UI.
            info.lpVerb, info.lpFile, info.nShow = 'open', str(picture), 1
            result = {}
            baseline = warnings()
            shell_script = Path(folder) / 'explorer-open.ps1'
            shell_script.write_text('param([string]$Media)\n(New-Object -ComObject Shell.Application).ShellExecute($Media, "", "", "open", 1)\n', encoding='ascii')
            process_script = Path(folder) / 'test-processes.ps1'
            process_script.write_text('param([string]$Media)\nGet-CimInstance Win32_Process | Where-Object { $_.Name -in @("umv.exe", "mpv.exe") -and $_.CommandLine -and $_.CommandLine.IndexOf($Media, [StringComparison]::OrdinalIgnoreCase) -ge 0 } | ForEach-Object { $_.ProcessId }\n', encoding='ascii')
            def test_processes():
                found = subprocess.run(['powershell.exe', '-NoProfile', '-File', str(process_script), '-Media', str(picture)], capture_output=True, text=True, check=True)
                return [int(line) for line in found.stdout.splitlines() if line.strip().isdigit()]
            def launch():
                if args.explorer:
                    launched = subprocess.run(['powershell.exe', '-NoProfile', '-File', str(shell_script), '-Media', str(picture)], capture_output=True)
                    result['ok'] = launched.returncode == 0
                    return
                c.windll.ole32.CoInitializeEx(None, 2)
                result['ok'] = bool(SHELL.ShellExecuteExW(c.byref(info)))
                c.windll.ole32.CoUninitialize()
            thread = threading.Thread(target=launch, daemon=True)
            thread.start()
            seen = False
            deadline = time.monotonic() + 8
            try:
                while time.monotonic() < deadline:
                    dialogs = warnings() - baseline
                    if dialogs:
                        seen = True
                        for hwnd in dialogs:
                            USER.PostMessageW(hwnd, 0x0010, 0, 0)
                        break
                    if result.get('ok') and (info.hProcess or args.explorer):
                        time.sleep(.5)
                        break
                    time.sleep(.1)
                thread.join(timeout=2)
                if args.explorer:
                    result['ok'] = result.get('ok') and bool(test_processes())
                print(args.extension, 'warning_shown=', seen, 'shell_opened=', result.get('ok', False), flush=True)
                return 0 if result.get('ok') and not seen else 1
            finally:
                if args.explorer:
                    for pid in test_processes():
                        subprocess.run(['powershell.exe', '-NoProfile', '-Command', f'Stop-Process -Id {pid} -Force -ErrorAction SilentlyContinue'], capture_output=True)
                if info.hProcess:
                    KERNEL.TerminateProcess(info.hProcess, 0)
                    KERNEL.CloseHandle(info.hProcess)
    finally:
        if args.trial_low_risk:
            with winreg.OpenKey(winreg.HKEY_CURRENT_USER, POLICY, 0, winreg.KEY_SET_VALUE) as key:
                if prior:
                    winreg.SetValueEx(key, 'LowRiskFileTypes', 0, prior[1], prior[0])
                else:
                    winreg.DeleteValue(key, 'LowRiskFileTypes')


if __name__ == '__main__':
    raise SystemExit(main())
