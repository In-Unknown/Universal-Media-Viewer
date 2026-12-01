"""Verify the maintained registration script repairs faults and then exits."""
import json,os,subprocess,sys,winreg
from pathlib import Path
sys.stdout.reconfigure(encoding='utf-8')
ROOT=Path(__file__).resolve().parents[2]
POLICY=json.loads((ROOT/'portable_config/windows/shell-policy.json').read_text())
HKCU=winreg.HKEY_CURRENT_USER

def main():
    faults=[(r'Software\Classes\.png\shellex\IconHandler','',POLICY['iconHandler']),
            (r'Software\Classes\io.mpv.file\shell\open\command','',f'"{ROOT / "build/runtime/mpv.exe"}" -- "%1"')]
    out=ROOT/'task-records/2026-11-18-portable-storage/verification';out.mkdir(parents=True,exist_ok=True)
    report_path=ROOT/'portable_config/cache/associations/repair-report.json'
    if report_path.exists():
        previous=json.loads(report_path.read_text(encoding='utf-8-sig'))
        if any('CLSID' in entry for entry in previous.get('removed',[])):
            (out/'legacy-registry-cleanup.json').write_text(json.dumps(previous,ensure_ascii=False,indent=2),encoding='utf-8')
    try:
        for path,name,_ in faults:
            with winreg.OpenKey(HKCU,path,0,winreg.KEY_SET_VALUE) as key:winreg.SetValueEx(key,name,0,winreg.REG_SZ,'mpv-manual-repair-test')
        env=os.environ.copy();runtime=ROOT/'portable_config/cache/runtime';env['TEMP']=env['TMP']=str(runtime)
        result=subprocess.run([str(Path(os.environ['SystemRoot'])/'System32/WindowsPowerShell/v1.0/powershell.exe'),'-NoProfile','-ExecutionPolicy','Bypass','-File',str(ROOT/'portable_config/windows/repair-shell.ps1')],env=env,capture_output=True,timeout=75,creationflags=subprocess.CREATE_NO_WINDOW)
        assert result.returncode==0,result.stderr.decode(errors='replace')
        for path,name,expected in faults:
            with winreg.OpenKey(HKCU,path) as key:assert winreg.QueryValueEx(key,name)[0]==expected,path
        with winreg.OpenKey(HKCU,r'Software\Microsoft\Windows\CurrentVersion\Run') as key:
            try:winreg.QueryValueEx(key,'mpv Viewer Associations')
            except FileNotFoundError:pass
            else:raise AssertionError('Repair enabled login startup')
        report={'passed':True,'faults_repaired':[f[0] for f in faults],'startup_absent':True,'repair_script_exit':result.returncode}
        (out/'manual-repair-report.json').write_text(json.dumps(report,indent=2),encoding='utf-8')
        print(json.dumps(report))
    finally:
        for path,name,expected in faults:
            with winreg.OpenKey(HKCU,path,0,winreg.KEY_SET_VALUE) as key:winreg.SetValueEx(key,name,0,winreg.REG_SZ,expected)
if __name__=='__main__':main()
