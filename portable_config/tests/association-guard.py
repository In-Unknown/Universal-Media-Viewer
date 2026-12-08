"""Verify all managed associations and event-driven repair in three categories."""
import argparse
import ctypes, json, os, subprocess, sys, time, winreg
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
OUT=ROOT/'task-records/2026-11-17-ncm-playback/verification'
STATUS=ROOT/'portable_config/cache/associations/association-status.json'
FORMATS=json.loads((ROOT/'portable_config/windows/media-formats.json').read_text())
POLICY=json.loads((ROOT/'portable_config/windows/shell-policy.json').read_text())
HKCU=winreg.HKEY_CURRENT_USER
sys.stdout.reconfigure(encoding='utf-8')
QUERY=ctypes.WinDLL('shlwapi').AssocQueryStringW
QUERY.argtypes=[ctypes.c_uint,ctypes.c_uint,ctypes.c_wchar_p,ctypes.c_wchar_p,ctypes.c_wchar_p,ctypes.POINTER(ctypes.c_uint)]
QUERY.restype=ctypes.c_long

def executable(ext):
    value=ctypes.create_unicode_buffer(32768);size=ctypes.c_uint(len(value))
    return value.value if QUERY(0,2,'.'+ext,'open',value,ctypes.byref(size))==0 else ''

def resolves_to_player(ext):
    return os.path.normcase(executable(ext))==os.path.normcase(str(ROOT/'build/runtime/mpv.exe'))

def read(path,name=''):
    try:
        with winreg.OpenKey(HKCU,path) as key:return winreg.QueryValueEx(key,name)[0]
    except FileNotFoundError:return None

def wait(check,seconds=5):
    end=time.monotonic()+seconds
    while time.monotonic()<end:
        try:
            result=check()
            if result:return result
        except (FileNotFoundError,json.JSONDecodeError):pass
        time.sleep(.03)
    raise AssertionError('Association repair timed out')

def status():return json.loads(STATUS.read_text())

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('sample', type=Path, help='NCM audio sample with embedded cover art')
    args = parser.parse_args()
    if not args.sample.is_file():
        parser.error('sample must be an existing file')
    OUT.mkdir(parents=True, exist_ok=True)
    wait(lambda:status().get('formats')==sum(map(len,FORMATS.values())))
    protected=[]
    effective=[]
    for kind,extensions in FORMATS.items():
        for ext in extensions:
            base=rf'Software\Classes\.{ext}'
            assert read(base)=='io.mpv.file',(ext,read(base))
            assert read(base,'mpv-viewer-kind')==kind
            assert read(rf'Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\.{ext}','ProgId')=='io.mpv.file'
            assert read(base+r'\shellex\IconHandler')==POLICY['iconHandler']
            expected=POLICY['nativeImageThumbnailHandler'] if kind=='image' and ext in POLICY['nativeImageExtensions'] else POLICY['thumbnailHandler']
            if ext=='svg' and (ROOT/'portable_config/windows'/POLICY['svgProviderPath']).exists():expected=POLICY['svgThumbnailHandler']
            assert read(base+'\\shellex\\'+POLICY['thumbnailInterface'])==expected,ext
            choice=read(rf'Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\.{ext}\UserChoice','ProgId')
            if choice is not None and choice not in POLICY['acceptedProgIds']:protected.append({'extension':ext,'choice':choice})
            effective.append({'extension':ext,'executable':executable(ext),'ok':resolves_to_player(ext)})
    assert all(item['ok'] for item in effective),[item for item in effective if not item['ok']]
    repairs=[]
    for path,name,wrong,expected in [
        (r'Software\Classes\.ncm','','mpv-association-test','io.mpv.file'),
        (r'Software\Classes\.png\shellex\IconHandler','','{00000000-0000-0000-0000-000000000000}',POLICY['iconHandler']),
        ('Software\\Classes\\.mp4\\shellex\\'+POLICY['thumbnailInterface'],'','{00000000-0000-0000-0000-000000000000}',POLICY['thumbnailHandler']),
        (r'Software\Classes\.flac','mpv-viewer-kind','video','audio')]:
        start=time.perf_counter()
        try:
            with winreg.CreateKey(HKCU,path) as key:winreg.SetValueEx(key,name,0,winreg.REG_SZ,wrong)
            wait(lambda:read(path,name)==expected)
            repairs.append({'path':path,'ms':round((time.perf_counter()-start)*1000,2)})
        finally:
            if read(path,name)!=expected:
                with winreg.CreateKey(HKCU,path) as key:winreg.SetValueEx(key,name,0,winreg.REG_SZ,expected)
    # Exercise the real default backend, not just Classes/icon repair. The
    # temporary application is registered but never launched.
    windows=ROOT/'portable_config/windows'
    powershell=str(Path(os.environ['SystemRoot'])/'System32/WindowsPowerShell/v1.0/powershell.exe')
    test_id='mpv-viewer.association-test'
    test_path='Software\\Classes\\'+test_id
    vendor=str(windows/'third-party/ps-sfta/SFTA.ps1').replace("'","''")
    try:
        with winreg.CreateKey(HKCU,test_path+r'\shell\open\command') as key:
            winreg.SetValueEx(key,'',0,winreg.REG_SZ,'"'+str(Path(os.environ['SystemRoot'])/'System32/notepad.exe')+'" "%1"')
        previous_changes=status()['total_changes']
        start=time.perf_counter()
        subprocess.run([powershell,'-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-Command',f". '{vendor}'; Set-FTA -ProgId '{test_id}' -Extension '.ncm'"],check=True,capture_output=True,timeout=20,creationflags=subprocess.CREATE_NO_WINDOW)
        # Windows may remove UserChoice and resolve through the correct Classes
        # registration. Judge the effective handler, not presence of this key.
        wait(lambda:status()['total_changes']>previous_changes and status()['ok'] and read(r'Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\.ncm\UserChoice','ProgId')!=test_id and resolves_to_player('ncm'),seconds=15)
        repairs.append({'path':'NCM UserChoice + effective Shell executable','ms':round((time.perf_counter()-start)*1000,2)})
    finally:
        if not resolves_to_player('ncm'):
            recovery=subprocess.run([powershell,'-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',str(windows/'set-default-associations.ps1'),'-ExtensionsCsv','ncm'],capture_output=True,timeout=20,creationflags=subprocess.CREATE_NO_WINDOW)
            if recovery.returncode:print('Recovery failed:',recovery.stdout.decode(errors='replace'),recovery.stderr.decode(errors='replace'))
        for suffix in (r'\shell\open\command',r'\shell\open',r'\shell',''):
            try:winreg.DeleteKey(HKCU,test_path+suffix)
            except FileNotFoundError:pass
        with winreg.OpenKey(HKCU,r'Software\Microsoft\Windows\CurrentVersion\ApplicationAssociationToasts',0,winreg.KEY_SET_VALUE) as key:
            try:winreg.DeleteValue(key,test_id+'_.ncm')
            except FileNotFoundError:pass
    # Configuration changes trigger a reload without restart.
    time.sleep(.5);previous=status()['checks'];os.utime(ROOT/'portable_config/windows/media-formats.json',None)
    wait(lambda:status()['checks']>previous)
    time.sleep(.7);before=status();time.sleep(1.2);after=status()
    assert after['checks']-before['checks']<=3,'Association guard is busy-looping'
    assert read(r'Software\Microsoft\Windows\CurrentVersion\Run','mpv Viewer Associations')
    assert after['ok'],after
    assert all(resolves_to_player(ext) for extensions in FORMATS.values() for ext in extensions)
    result=subprocess.run([str(ROOT/'portable_config/tests/shell-open-probe.exe'),str(args.sample.resolve())],capture_output=True,timeout=10,creationflags=subprocess.CREATE_NO_WINDOW)
    assert result.returncode==0,result.stdout.decode(errors='replace')
    report={'maintenance_test_passed':True,'all_defaults_set':not protected,'protected_defaults':protected,'managed':{k:len(v) for k,v in FORMATS.items()},'repairs':repairs,'idle_checks':after['checks']-before['checks'],'shell_execute':result.stdout.decode(errors='replace'),'status':after}
    (OUT/'association-report.json').write_text(json.dumps(report,ensure_ascii=False,indent=2),encoding='utf-8')
    (OUT/'association-effective.json').write_text(json.dumps(effective,ensure_ascii=False,indent=2),encoding='utf-8')
    print(json.dumps(report,ensure_ascii=False))
if __name__=='__main__':main()
