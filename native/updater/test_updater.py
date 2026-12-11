"""Exercise the actual updater with synthetic releases and isolated Windows packages.
Network and system integration scripts are replaced; file lifecycle and Inno are real.
"""
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import time
import uuid
import zipfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'release'))
from build_release import find_iscc


def run(args, **kw):
    result = subprocess.run([str(a) for a in args], capture_output=True, text=True,
                            encoding='utf-8', errors='replace', timeout=180, **kw)
    if result.returncode:
        raise AssertionError(result.stdout + result.stderr)
    return result.stdout


def write(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding='utf-8-sig')


def manifest(root, version):
    files = {p.relative_to(root).as_posix(): {'sha256': hashlib.sha256(p.read_bytes()).hexdigest(), 'bytes': p.stat().st_size}
             for p in root.rglob('*') if p.is_file() and p.name != 'RELEASE-MANIFEST.json'}
    (root / 'RELEASE-MANIFEST.json').write_text(json.dumps({'version': version, 'files': files}), encoding='utf-8')


def main():
    work = Path(tempfile.mkdtemp(prefix='umv-updater-tests-'))
    print('Test artifacts:', work, flush=True)
    csc = Path(os.environ['WINDIR']) / 'Microsoft.NET/Framework64/v4.0.30319/csc.exe'
    app = work / 'App.cs'
    write(app, 'using System;using System.IO;class App{static void Main(){File.WriteAllText(Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"launched.txt"),"ok");}}')
    run([csc, '/nologo', '/target:winexe', '/out:' + str(work / 'umv.exe'), app])
    def stage(version, kind):
        target = work / (kind + '-' + version)
        target.mkdir()
        shutil.copy2(work / 'umv.exe', target / 'umv.exe')
        shutil.copy2(ROOT / 'build/runtime/umv-updater.exe', target / 'umv-updater.exe')
        (target / 'INSTALLATION.json').write_text(json.dumps({'kind': kind}), encoding='utf-8')
        (target / 'payload.txt').write_text(version)
        for name in ('install-shell.ps1', 'install-media-source.ps1', 'install-association-guard.ps1', 'uninstall-runtime.ps1', 'uninstall-explorer.ps1'):
            write(target / 'portable_config/windows' / name, "# Isolated fixture: no registry or real process changes.\nexit 0\n")
        shutil.copy2(ROOT / 'portable_config/windows/uninstall-portable.ps1', target / 'portable_config/windows/uninstall-portable.ps1')
        shutil.copy2(ROOT / 'portable_config/icons/app.ico', target / 'portable_config/icons/app.ico') if (target / 'portable_config/icons').exists() else None
        (target / 'portable_config/icons').mkdir(exist_ok=True)
        shutil.copy2(ROOT / 'portable_config/icons/app.ico', target / 'portable_config/icons/app.ico')
        manifest(target, version)
        return target
    old = stage('1.0.0', 'portable')
    cache = old / 'portable_config/cache/runtime/update-check.json'
    cache.parent.mkdir(parents=True, exist_ok=True)
    cache.write_text(json.dumps({'status': 'current', 'current_version': '1.0.0', 'package_kind': 'portable'}))
    checked = run([ROOT / 'build/runtime/umv-updater.exe', '--check', old])
    assert json.loads(checked)['status'] == 'current'
    invalid = subprocess.run([str(ROOT / 'build/runtime/umv-updater.exe'), '--check', str(work / 'missing')], capture_output=True, timeout=15)
    assert invalid.returncode == 1 and json.loads(invalid.stdout.decode('utf-8'))['status'] == 'error'
    print('PASS real GUI-subsystem executable JSON pipe and UTF-8 errors', flush=True)
    versioned_portable = work / 'versioned-portable/umv-1.0.0'
    shutil.copytree(old, versioned_portable)
    shortcuts = work / 'shortcuts'
    shortcuts.mkdir()
    ps_work = str(work).replace("'", "''")
    run(['powershell.exe', '-NoProfile', '-Command',
         "$w='" + ps_work + "'; $s=New-Object -ComObject WScript.Shell; "
         "$l=$s.CreateShortcut((Join-Path $w 'shortcuts/owned.lnk')); "
         "$r=Join-Path $w 'versioned-portable/umv-1.0.0'; "
         "$l.TargetPath=Join-Path $r 'umv.exe'; $l.WorkingDirectory=$r; "
         "$l.IconLocation=(Join-Path $r 'umv.exe')+',0'; $l.Arguments='--idle=yes'; $l.Save(); "
         "$l=$s.CreateShortcut((Join-Path $w 'shortcuts/unrelated.lnk')); "
         "$l.TargetPath=Join-Path $w 'versioned-portable/umv-1.0.0-other/umv.exe'; $l.Save()"])
    new = stage('1.0.1', 'portable')
    archive = work / 'portable.zip'
    with zipfile.ZipFile(archive, 'w') as z:
        for p in new.rglob('*'):
            if p.is_file(): z.write(p, 'umv-1.0.1/' + p.relative_to(new).as_posix())
    # Compile the actual installer recipe, substituting only media/network setup
    # and machine integration, with a unique per-user AppId for isolation.
    template = (ROOT / 'release/installer.iss').read_text(encoding='utf-8')
    template = template.replace('AppId={{54E48A37-9130-4F7B-9471-6541A2B793E8}', 'AppId={{5C5B47C8-0855-4FAE-A741-9C8FBC88F19D}')
    template = template.replace('PrivilegesRequired=admin', 'PrivilegesRequired=lowest')
    template = re.sub(r'(?m)^Name: "\{autoprograms\}.*\n', '', template)
    template = template.replace('MessagesFile: "languages\\ChineseSimplified.isl"', 'MessagesFile: "' + str(ROOT / 'release/languages/ChineseSimplified.isl') + '"')
    template = template.replace('#include "installer-media.iss"', '')
    template = template.replace('#include "installer-uninstall.iss"', '#include "' + str(ROOT / 'release/installer-uninstall.iss') + '"')
    write(work / 'installer.iss', template)
    write(work / 'installer-register.ps1', 'param([string]$Script,[string]$LogDir)\n& $Script\nexit $LASTEXITCODE\n')
    setup_old = stage('1.0.0', 'installer')
    setup_new = stage('1.0.1', 'installer')
    for source, name, version in [(setup_old, 'old-setup', '1.0.0'), (setup_new, 'new-setup', '1.0.1')]:
        run([find_iscc(), '/Qp', '/DStage=' + str(source), '/DVersion=' + version,
             '/DOutputDir=' + str(work), '/DInstallerBase=' + name, work / 'installer.iss'])
    install = work / 'installed'
    run([work / 'old-setup.exe', '/VERYSILENT', '/SUPPRESSMSGBOXES', '/SP-', '/NORESTART',
         '/TASKS=!maintainassociations', '/DIR=' + str(install)])
    assert 'Tasks=' in (install / 'INSTALLATION.ini').read_text()
    harness = work / 'Tests.cs'
    write(harness, r'''
using System;using System.IO;using System.IO.Compression;using System.Collections.Generic;using System.Threading;using System.Web.Script.Serialization;using Umv.Update;
class Tests {
 static string work;static int count;
 static void Yes(bool value,string name){if(!value)throw new Exception(name);Console.WriteLine("PASS "+name);count++;}
 static void Reject(Action action,string name){try{action();}catch(Exception){Yes(true,name);return;}throw new Exception("not rejected: "+name);}
 static string J(object value){return new JavaScriptSerializer().Serialize(value);}
 static Dictionary<string,object> Release(string kind,string payload){return Updater.Object(J(new{tag_name="v1.0.1",draft=false,prerelease=false,html_url="https://github.com/"+Updater.Repository+"/releases/tag/v1.0.1",assets=new[]{new{name="umv-1.0.1-windows-x64-"+(kind=="portable"?"portable.zip":"setup.exe"),browser_download_url="https://github.com/"+Updater.Repository+"/releases/download/v1.0.1/umv-1.0.1-windows-x64-"+(kind=="portable"?"portable.zip":"setup.exe"),size=new FileInfo(payload).Length,digest="sha256:"+Updater.Hash(payload)}}}));}
 static string Job(string root,string kind){string dir=Path.Combine(Path.GetTempPath(),"umv-update-"+Guid.NewGuid().ToString("N"));Directory.CreateDirectory(dir);File.WriteAllText(Path.Combine(dir,"job.json"),J(new{root=root,kind=kind,version="1.0.0",manifest_sha256=Updater.Hash(Path.Combine(root,"RELEASE-MANIFEST.json")),maintain=false}));if(File.Exists(Path.Combine(root,"INSTALLATION.ini")))File.Copy(Path.Combine(root,"INSTALLATION.ini"),Path.Combine(dir,"INSTALLATION.ini"));return dir;}
 static void Pipeline(string root,string kind,string payload){
 string target=Updater.UpdateRoot(root,"1.0.1"),dir=Job(root,kind);var release=Release(kind,payload);Updater.TestText=url=>J(release);Updater.TestDownload=(info,file)=>File.Copy(payload,file);
 File.WriteAllText(Path.Combine(root,"old-only.txt"),"old");Updater.Apply(dir);
 Yes(!File.Exists(Path.Combine(target,"old-only.txt")),kind+" old content removed");
 if(root!=target)Yes(!Directory.Exists(root),kind+" old version directory removed");
 Yes(File.ReadAllText(Path.Combine(target,"payload.txt"))=="1.0.1",kind+" new payload installed at expected path");
 Yes(Updater.Kind(target)==kind,kind+" distribution preserved");
 Yes(Updater.CompletedRoot(dir,root)==target,kind+" broker resolves actual new root");
 var recovery=Updater.Object(File.ReadAllText(Path.Combine(dir,"recovery.json")));
 Yes(Updater.Text(recovery,"root")==root && Updater.Text(recovery,"target")==target,kind+" recovery records both paths");
 for(int i=0;i<100 && !File.Exists(Path.Combine(target,"launched.txt"));i++)Thread.Sleep(50);
 Yes(File.Exists(Path.Combine(target,"launched.txt")),kind+" new process launched from target");
 if(kind=="installer"){
 Thread.Sleep(1500);Yes(File.Exists(Path.Combine(target,"unins000.exe")),"new uninstaller survives old delayed cleanup");
 Yes(File.ReadAllText(Path.Combine(target,"portable_config/windows/installation-mode.flag"))=="disabled","installer checkbox preserved without wizard");
 Yes(File.ReadAllText(Path.Combine(target,"INSTALLATION.ini")).Contains("Dir="+target),"installer options record the new directory");
 }
 Yes(Directory.Exists(Path.Combine(dir,"previous")),kind+" recovery copy created outside installation");Updater.DeleteTree(dir,dir);
 }
 static void RunSetup(string file,string args){using(var p=System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(file,args){UseShellExecute=false,CreateNoWindow=true})){p.WaitForExit();Yes(p.ExitCode==0,"isolated setup/uninstall succeeds");}}
 static int Main(string[] args){try{Console.OutputEncoding=new System.Text.UTF8Encoding(false);work=args[0];Updater.TestShortcutFolders=new[]{Path.Combine(work,"shortcuts")};
 Yes(Updater.Compare("0.3.10","0.3.9")>0,"numeric versions");Yes(Updater.Compare("0.4.0","0.3.99")>0,"minor versions");Yes(Updater.Compare("0.3.6","0.3.6gamma")>0 && Updater.Compare("0.3.6alpha","0.3.6beta")>0,"project prerelease progression");
 Reject(()=>Updater.Compare("unknown","1.0.0"),"invalid version");Reject(()=>Updater.AssetUrl("https://example.com/setup.exe"),"foreign download host");Reject(()=>Updater.SafeRoot(Path.GetPathRoot(work)),"drive root deletion rejected");Reject(()=>Updater.DeleteTree(work,Path.Combine(work,"child")),"mismatched removal target");
 string portable=Path.Combine(work,"portable.zip"),root=Path.Combine(work,"portable-1.0.0");var release=Release("portable",portable);
 Yes(Updater.Text(Updater.ReleaseResult("1.0.0","portable",release),"status")=="available","newer release detected");Yes(Updater.Text(Updater.ReleaseResult("1.0.1","portable",release),"status")=="current","same version current");Yes(Updater.Text(Updater.ReleaseResult("1.0.2","portable",release),"status")=="current","local newer not downgraded");Reject(()=>Updater.ReleaseResult("1.0.0","installer",release),"missing matching asset rejected");
 string bad=Path.Combine(work,"traversal.zip");using(var z=ZipFile.Open(bad,ZipArchiveMode.Create)){z.CreateEntry("umv-1.0.1/../escape.txt");}Reject(()=>Updater.Extract(bad,Path.Combine(work,"bad-extract"),"1.0.1"),"archive traversal rejected");
 string job=Job(root,"portable");Updater.TestText=url=>J(release);Updater.TestDownload=(info,file)=>File.WriteAllText(file,"bad");Reject(()=>Updater.Apply(job),"corrupt download rejected before uninstall");Yes(File.Exists(Path.Combine(root,"umv.exe")) && !Directory.Exists(Path.Combine(job,"previous")),"failed download preserves old installation");Updater.DeleteTree(job,job);
 string named=Path.Combine(work,@"versioned-portable\umv-1.0.0"),destination=Path.Combine(work,@"versioned-portable\umv-1.0.1");
 Yes(Updater.UpdateRoot(Path.Combine(work,"umv-0.3.6beta"),"0.3.7")==Path.Combine(work,"umv-0.3.7"),"beta folder switches to stable version");
 Yes(Updater.UpdateRoot(Path.Combine(work,"UMV"),"0.3.7")==Path.Combine(work,"UMV"),"fixed folder remains unchanged");
 Yes(Updater.UpdateRoot(Path.Combine(work,"umv-custom"),"0.3.7")==Path.Combine(work,"umv-custom"),"custom folder remains unchanged");
 Yes(Updater.CaptureShortcuts(named).Count==1,"only links owned by the original root are captured");
 Directory.CreateDirectory(destination);File.WriteAllText(Path.Combine(destination,"keep.txt"),"keep");
 job=Job(named,"portable");bool downloaded=false;Updater.TestDownload=(info,file)=>{downloaded=true;File.Copy(portable,file);};
 Reject(()=>Updater.Apply(job),"existing target blocks before download or uninstall");
 Yes(!downloaded && File.ReadAllText(Path.Combine(named,"payload.txt"))=="1.0.0" && File.ReadAllText(Path.Combine(destination,"keep.txt"))=="keep","collision preserves both directories");
 Updater.DeleteTree(job,job);Updater.DeleteTree(destination,destination);
 string localRecord=Path.Combine(work,"deployment-record.json");File.WriteAllText(localRecord,J(new{runtime=named,version="1.0.0",component_overrides=new{test=true}}));
 File.WriteAllText(Path.Combine(named,"LOCAL-DEPLOYMENT.json"),J(new{path=localRecord}));
 Pipeline(root,"portable",portable);Pipeline(named,"portable",portable);
 var receipt=Updater.Object(File.ReadAllText(localRecord));
 Yes(Updater.Text(receipt,"runtime")==destination && Updater.Text(receipt,"version")=="1.0.1" && Updater.Text(receipt,"archive_sha256")==Updater.Hash(portable),"local deployment record follows actual version and root");
 Yes(!receipt.ContainsKey("component_overrides") && File.Exists(Path.Combine(destination,"LOCAL-DEPLOYMENT.json")),"obsolete component overrides cleared and deployment marker preserved");
 Yes(Updater.CaptureShortcuts(named).Count==0 && Updater.CaptureShortcuts(destination).Count==1,"shortcut moved to new version path");
 Pipeline(Path.Combine(work,"installed"),"installer",Path.Combine(work,"new-setup.exe"));
 string uninstall=Path.Combine(work,@"installed\unins000.exe");RunSetup(uninstall,"/VERYSILENT /SUPPRESSMSGBOXES /NORESTART");
 for(int i=0;i<200 && File.Exists(uninstall);i++)Thread.Sleep(100);Yes(!File.Exists(uninstall),"fixed installer uninstalled before second case");
 string installed=Path.Combine(work,@"versioned-installer\umv-1.0.0");
 RunSetup(Path.Combine(work,"old-setup.exe"),"/VERYSILENT /SUPPRESSMSGBOXES /SP- /NORESTART /TASKS=!maintainassociations /DIR="+Updater.Quote(installed));
 Pipeline(installed,"installer",Path.Combine(work,"new-setup.exe"));
 Console.WriteLine("PASS total="+count);return 0;
 }catch(Exception e){Console.Error.WriteLine(e);return 1;}}
}
''')
    run([csc, '/nologo', '/target:exe', '/define:UPDATER_TEST', '/main:Tests', '/platform:x64',
         '/r:System.Web.Extensions.dll', '/r:System.Windows.Forms.dll', '/r:System.Drawing.dll',
         '/r:System.IO.Compression.dll', '/r:System.IO.Compression.FileSystem.dll',
         '/out:' + str(work / 'Tests.exe'), ROOT / 'native/updater/Updater.cs', harness])
    try:
        print(run([work / 'Tests.exe', work]), flush=True)
    finally:
        install = next((p for p in (work / 'versioned-installer/umv-1.0.1', work / 'versioned-installer/umv-1.0.0', install)
                        if (p / 'unins000.exe').is_file()), install)
        uninstaller = install / 'unins000.exe'
        if uninstaller.is_file():
            run([uninstaller, '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART'])
            deadline = time.monotonic() + 20
            while uninstaller.exists() and time.monotonic() < deadline:
                time.sleep(.1)
            assert not uninstaller.exists()
            assert not (install / 'umv.exe').exists()
            assert not (install / 'INSTALLATION.ini').exists()
            print('PASS normal uninstall removes saved installation options', flush=True)
    # The production temp broker checks the real anonymous API, sees this
    # deliberately higher synthetic version, then exits and deletes itself.
    broker_root = stage('9999.0.0', 'portable')
    worker = Path(tempfile.gettempdir()) / ('umv-update-' + uuid.uuid4().hex)
    worker.mkdir()
    shutil.copy2(ROOT / 'build/runtime/umv-updater.exe', worker / 'umv-updater.exe')
    (worker / 'job.json').write_text(json.dumps({'root': str(broker_root), 'kind': 'portable', 'version': '9999.0.0',
        'manifest_sha256': hashlib.sha256((broker_root / 'RELEASE-MANIFEST.json').read_bytes()).hexdigest(),
        'maintain': False, 'broker': True, 'elevate': False}), encoding='utf-8')
    run([worker / 'umv-updater.exe', '--broker'])
    deadline = time.monotonic() + 20
    while worker.exists() and time.monotonic() < deadline:
        time.sleep(.1)
    assert not worker.exists(), 'temporary updater did not clean itself'
    assert (broker_root / 'launched.txt').is_file(), 'broker did not restart at original privilege level'
    print('PASS production copied broker/worker, anonymous no-downgrade check, restart and self-cleanup', flush=True)
    print('PASS isolated updater tests; artifacts retained for review:', work)


if __name__ == '__main__':
    main()
