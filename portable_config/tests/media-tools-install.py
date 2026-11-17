"""Startup success/failure, offline hash rejection and concurrent install locks.

Run after a real install; no network and no changes to production dependencies.
"""
import ctypes as c
from ctypes import wintypes as w
import json, os, shutil, subprocess, time
from pathlib import Path
from player_session import Player, ROOT

OUT=ROOT/'portable_config/cache/media-tools-install-test'
CONFIG=ROOT/'portable_config'
PS=Path(os.environ['SystemRoot'])/'System32/WindowsPowerShell/v1.0/powershell.exe'
INSTALLER=CONFIG/'windows/ensure-media-tools.ps1'
TOOLS=CONFIG/'windows/ffmpeg/bin'

def ps(*args):
    return [str(PS),'-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',str(INSTALLER),*map(str,args)]

def link_tools(dest):
    dest.mkdir(parents=True,exist_ok=True)
    for name in ('ffmpeg.exe','ffprobe.exe'):
        if not (dest/name).exists():(dest/name).hardlink_to(TOOLS/name)

def configuration(name,success):
    dest=OUT/name/'config';dest.mkdir(parents=True,exist_ok=True)
    for folder in ('scripts','script-modules','script-opts','icons','shaders'):
        shutil.copytree(CONFIG/folder,dest/folder,dirs_exist_ok=True)
    for file in ('mpv.conf','input.conf'):shutil.copy2(CONFIG/file,dest/file)
    windows=dest/'windows';windows.mkdir(exist_ok=True)
    for name in ('ffmpeg.exe','ffprobe.exe'):(windows/'ffmpeg/bin'/name).unlink(missing_ok=True)
    for file in ('viewer-window-style-v5.dll','viewer-taskbar-group-v2.dll','cover-worker.exe',
                 'media-tools.json','media-source-formats.conf','media-formats.json'):
        shutil.copy2(CONFIG/'windows'/file,windows/file)
    # Exercise the real Lua owner with a deterministic installer completion.
    body="param([string]$StatusPath)\nStart-Sleep -Milliseconds 700\n"
    if success:
        body+="[IO.Directory]::CreateDirectory((Join-Path $PSScriptRoot 'ffmpeg/bin')) | Out-Null\n"
        for file in ('ffmpeg.exe','ffprobe.exe'):
            source=str(TOOLS/file).replace("'","''")
            body+=f"New-Item -ItemType HardLink -Path (Join-Path $PSScriptRoot 'ffmpeg/bin/{file}') -Value '{source}' | Out-Null\n"
    else:body+="throw 'Simulated network failure'\n"
    (windows/'ensure-media-tools.ps1').write_text(body,encoding='utf-8')
    return dest

def main():
    OUT.mkdir(parents=True,exist_ok=True)
    # Exact, verified artifacts from the normal install are sufficient here.
    sample=OUT/'audio.mp3'
    subprocess.run([str(TOOLS/'ffmpeg.exe'),'-v','error','-y','-f','lavfi','-i','sine=duration=3',str(sample)],check=True)
    report={}
    for name,success in [('ready',True),('failure',False)]:
        config=configuration(name,success)
        with Player(OUT/name/'player',extra_args=['--config-dir='+str(config),'--mute=yes',str(sample)]) as p:
            p.wait(lambda:p.prop('audio-params'),15)
            state=p.prop('user-data/viewer/dependencies')
            assert state['state']==('ready' if success else 'error'),state
            report[name]={'state':state['state'],'basic_playback':True}
        log=(OUT/name/'player/player.log').read_text(encoding='utf-8',errors='replace')
        assert 'Lua error' not in log and 'stack traceback' not in log,name
    bad=OUT/'invalid.zip';bad.write_bytes(b'not a verified distribution')
    failed=subprocess.run(ps('-InstallDirectory',OUT/'invalid','-PackagePath',bad),capture_output=True,timeout=15)
    assert failed.returncode!=0
    assert not (OUT/'invalid/bin/ffmpeg.exe').exists()
    assert not (OUT/'invalid/.install-stage').exists()
    report['invalid_package_rejected']=True
    # Two installers wait behind one writer; after publication both finish
    # without downloading again. Use Windows sharing semantics, not a mock lock.
    dest=OUT/'concurrent';dest.mkdir(exist_ok=True)
    for name in ('ffmpeg.exe','ffprobe.exe'):(dest/'bin'/name).unlink(missing_ok=True)
    for i in range(2):(OUT/f'lock-{i}.json').unlink(missing_ok=True)
    k=c.WinDLL('kernel32',use_last_error=True)
    k.CreateFileW.argtypes=[w.LPCWSTR,w.DWORD,w.DWORD,c.c_void_p,w.DWORD,w.DWORD,w.HANDLE]
    k.CreateFileW.restype=w.HANDLE;k.CloseHandle.argtypes=[w.HANDLE]
    lock=k.CreateFileW(str(dest/'.install.lock'),0xC0000000,0,None,4,0x80,None)
    assert lock!=w.HANDLE(-1).value
    processes=[]
    try:
        for i in range(2):
            processes.append(subprocess.Popen(ps('-InstallDirectory',dest,'-StatusPath',OUT/f'lock-{i}.json'),stdout=subprocess.PIPE,stderr=subprocess.PIPE))
        for i in range(2):
            status=OUT/f'lock-{i}.json'
            Player.wait(lambda:status.exists() and json.loads(status.read_text())['state']=='waiting',10)
        assert all(p.poll() is None for p in processes)
        link_tools(dest/'bin')
    finally:k.CloseHandle(lock)
    for p in processes:
        stdout,stderr=p.communicate(timeout=10);assert p.returncode==0,stderr.decode(errors='replace')
    report['concurrent_installers']=True
    (OUT/'report.json').write_text(json.dumps(report,indent=2),encoding='utf-8')
    print(json.dumps(report))

if __name__=='__main__':main()
