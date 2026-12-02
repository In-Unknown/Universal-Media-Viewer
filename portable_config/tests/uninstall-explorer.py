"""Run the production uninstall callback against two files held by Windows Explorer.

Only synthetic files under the temporary fixture are opened. Shell registration
steps are stubs so this test does not change the user's file associations.
"""
import ctypes as c
from ctypes import wintypes as w
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time

from player_session import ROOT

sys.path.insert(0, str(ROOT / 'release'))
from build_release import find_iscc

kernel = c.WinDLL('kernel32', use_last_error=True)
user = c.WinDLL('user32', use_last_error=True)
user.GetShellWindow.restype = w.HWND
user.GetWindowThreadProcessId.argtypes = [w.HWND, c.POINTER(w.DWORD)]
kernel.OpenProcess.argtypes = [w.DWORD, w.BOOL, w.DWORD]
kernel.OpenProcess.restype = w.HANDLE
kernel.GetCurrentProcess.restype = w.HANDLE
kernel.CreateFileW.argtypes = [w.LPCWSTR, w.DWORD, w.DWORD, c.c_void_p, w.DWORD, w.DWORD, w.HANDLE]
kernel.CreateFileW.restype = w.HANDLE
kernel.DuplicateHandle.argtypes = [w.HANDLE, w.HANDLE, w.HANDLE, c.POINTER(w.HANDLE), w.DWORD, w.BOOL, w.DWORD]
kernel.CloseHandle.argtypes = [w.HANDLE]


def desktop_pid():
    pid = w.DWORD()
    user.GetWindowThreadProcessId(user.GetShellWindow(), c.byref(pid))
    return pid.value


def give_read_handle_to_shell(shell, path):
    # Duplicate only a read-only file handle; Explorer holds it until it exits.
    directory = path.is_dir()
    local = kernel.CreateFileW(str(path), 0x80000000, 1, None, 3, 0x02000000 if directory else 0, None)
    assert local != w.HANDLE(-1).value
    remote = w.HANDLE()
    try:
        assert kernel.DuplicateHandle(kernel.GetCurrentProcess(), local, shell, c.byref(remote), 0, False, 2)
    finally:
        kernel.CloseHandle(local)
    if directory:
        return remote
    try:
        path.unlink()
    except PermissionError:
        return remote
    raise AssertionError('Fixture was not locked')


def test(work):
    stage = work / 'stage'
    scripts = stage / 'portable_config/windows'
    scripts.mkdir(parents=True)
    for name in ['install-association-guard','uninstall-runtime','install-media-source','install-shell']:
        (scripts / (name+'.ps1')).write_text('exit 0')
    shutil.copyfile(ROOT / 'portable_config/windows/uninstall-explorer.ps1', scripts / 'uninstall-explorer.ps1')
    rels = ['portable_config/windows/media-shell-v12.dll', 'preview-fixture.bin']
    for rel in rels:
        (stage / rel).write_bytes(b'UMV fixture')
    (stage/'RELEASE-MANIFEST.json').write_text(json.dumps({'files':{rel:{} for rel in rels}}))
    iss = work/'fixture.iss'
    iss.write_text(f'#define Stage "{stage}"\n[Setup]\nAppName=UMV cleanup regression\nAppVersion=1\n'
                   f'DefaultDirName={work / "installed"}\nOutputDir={work}\nOutputBaseFilename=setup\n'
                   'PrivilegesRequired=lowest\nCreateUninstallRegKey=no\nUsePreviousAppDir=no\n'
                   'ArchitecturesInstallIn64BitMode=x64\n[Files]\nSource: "{#Stage}\\*"; DestDir: "{app}"; Flags: recursesubdirs\n'
                   f'#include "{ROOT / "release/installer-uninstall.iss"}"\n', encoding='utf-8-sig')
    compile_result = subprocess.run([find_iscc(),iss],capture_output=True)
    assert compile_result.returncode == 0, compile_result.stdout.decode(errors='replace')[-1900:]+compile_result.stderr.decode(errors='replace')[-900:]
    for locked in (False, True):
        app = work / ('occupied' if locked else 'free')
        flags = ['/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART']
        subprocess.run([work/'setup.exe', *flags, '/DIR='+str(app)],check=True,timeout=40)
        initial = desktop_pid()
        assert initial
        process = kernel.OpenProcess(0x0040,False,initial)
        assert process
        remote = []
        try:
            if locked:
                for path in [*(app/rel for rel in rels),app]:
                    remote.append(give_read_handle_to_shell(process,path))
            log = work / ('locked.log' if locked else 'free.log')
            sub = subprocess.run([next(app.glob('unins*.exe')),*flags,'/LOG='+str(log)],timeout=90)
            lines = log.read_text('utf-8-sig',errors='replace')
            for _ in range(50):
                if not app.exists() and desktop_pid():break
                time.sleep(.1)
            assert sub.returncode==0 and not app.exists(), (sub.returncode,lines[-2200:])
            assert desktop_pid() and (desktop_pid()!=initial)==locked, ('desktop PID mismatch',locked,initial,desktop_pid())
            print('PASS', 'two Explorer file locks and an open directory released, new desktop ready' if locked else 'unlocked removal preserved desktop PID',flush=True)
        finally:
            # On a failed test, release only the synthetic handles we supplied.
            if desktop_pid()==initial:
                for handle in remote:
                    copy=w.HANDLE()
                    if kernel.DuplicateHandle(process,handle,kernel.GetCurrentProcess(),c.byref(copy),0,False,3):
                        kernel.CloseHandle(copy)
            kernel.CloseHandle(process)


if __name__=='__main__':
    scratch=ROOT/'portable_config/cache/uninstall-regression'
    scratch.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=scratch) as temp:
        test(Path(temp))
