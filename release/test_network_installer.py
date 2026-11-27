"""Exercise Inno's external payload installation with a tiny local HTTP ZIP."""
from __future__ import annotations

import hashlib
import http.server
import subprocess
import tempfile
import threading
import zipfile
from pathlib import Path

from build_release import ROOT, find_iscc


def main() -> None:
    cache = ROOT / "portable_config/cache"
    cache.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="installer-smoke-", dir=cache) as temporary:
        work = Path(temporary)
        archive = work / "payload.zip"
        with zipfile.ZipFile(archive, "w") as output:
            output.writestr("umv-smoke/umv.exe", b"MZ synthetic installer payload")
            output.writestr("umv-smoke/portable_config/windows/install-shell.ps1", b"# synthetic\n")
        digest = hashlib.sha256(archive.read_bytes()).hexdigest()

        class Handler(http.server.SimpleHTTPRequestHandler):
            def __init__(self, *args, **kwargs):
                super().__init__(*args, directory=str(work), **kwargs)

            def log_message(self, *_args):
                pass

        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            script = (ROOT / "release/installer-runtime.ps1").as_posix()
            destination = (work / "installed").as_posix()
            source = work / "smoke.iss"
            source.write_text(r'''
[Setup]
AppId={{50FB168C-876B-4A89-854C-CB25C341744F}
AppName=UMV installer smoke
AppVersion=1
DefaultDirName=__DESTINATION__
PrivilegesRequired=lowest
OutputDir=__OUTPUT__
OutputBaseFilename=smoke-setup
Uninstallable=yes
[Files]
Source: "{tmp}\umv-runtime\umv-smoke\*"; DestDir: "{app}"; Flags: external recursesubdirs createallsubdirs ignoreversion
Source: "__SCRIPT__"; Flags: dontcopy
[Code]
function PrepareToInstall(var NeedsRestart: Boolean): String;
var Shell, Parameters: String; ResultCode: Integer;
begin
  Result := '';
  DownloadTemporaryFile('__URL__', 'umv-runtime.zip', '__SHA__', nil);
  ExtractTemporaryFile('installer-runtime.ps1');
  Shell := ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe');
  Parameters := '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' +
    ExpandConstant('{tmp}\installer-runtime.ps1') + '" -Archive "' +
    ExpandConstant('{tmp}\umv-runtime.zip') + '" -Destination "' +
    ExpandConstant('{tmp}\umv-runtime') + '" -Version "smoke"';
  if not Exec(Shell, Parameters, '', SW_HIDE, ewWaitUntilTerminated, ResultCode) or (ResultCode <> 0) then
    Result := 'Runtime extraction failed';
end;
'''.replace("__DESTINATION__", destination).replace("__OUTPUT__", work.as_posix())
                .replace("__SCRIPT__", script)
                .replace("__URL__", f"http://127.0.0.1:{server.server_port}/payload.zip")
                .replace("__SHA__", digest), encoding="utf-8")
            subprocess.run([str(find_iscc()), str(source)], check=True, capture_output=True, text=True)
            installer = work / "smoke-setup.exe"
            subprocess.run([str(installer), "/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART"],
                           check=True, timeout=90)
            installed = work / "installed"
            assert (installed / "umv.exe").read_bytes() == b"MZ synthetic installer payload"
            uninstaller = installed / "unins000.exe"
            assert uninstaller.is_file()
            subprocess.run([str(uninstaller), "/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART"],
                           check=True, timeout=90)
            assert not (installed / "umv.exe").exists()
            bad = work / "smoke-bad.iss"
            bad.write_text(source.read_text(encoding="utf-8")
                           .replace(digest, "0" * 64)
                           .replace("smoke-setup", "smoke-bad-setup")
                           .replace(destination, (work / "bad-install").as_posix())
                           .replace("50FB168C-876B-4A89-854C-CB25C341744F",
                                    "F54742A7-9581-409D-B5D7-3041169CDB7A"), encoding="utf-8")
            subprocess.run([str(find_iscc()), str(bad)], check=True, capture_output=True, text=True)
            rejected = subprocess.run([str(work / "smoke-bad-setup.exe"), "/VERYSILENT",
                                       "/SUPPRESSMSGBOXES", "/NORESTART"], timeout=90)
            assert rejected.returncode != 0 and not (work / "bad-install/umv.exe").exists()
            print("PASS local download, SHA-256 rejection, external install and tracked uninstall")
        finally:
            server.shutdown()
            thread.join(timeout=5)


if __name__ == "__main__":
    main()
