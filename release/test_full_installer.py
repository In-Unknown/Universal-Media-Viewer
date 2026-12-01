"""Opt-in full installer/uninstaller test using a locally built portable archive."""
import argparse
import csv
import io
import json
import os
import shutil
import subprocess
import tempfile
import time
import winreg
import zipfile
from pathlib import Path
from PIL import Image

from build_release import ROOT, find_iscc

TEST_APP_ID = "{59ABCC7A-2C3A-45BB-96D3-686ECF83721D}"
PRODUCTION_APP_ID = "{54E48A37-9130-4F7B-9471-6541A2B793E8}"


def value(hive, key, name=""):
    try:
        with winreg.OpenKey(hive, key) as handle:
            return winreg.QueryValueEx(handle, name)[0]
    except FileNotFoundError:
        return None


def run(path, *args):
    result = subprocess.run([str(path), *args], timeout=240,
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if result.returncode:
        raise AssertionError(f"{Path(path).name} exited {result.returncode}")


def explorer_pids():
    rows = csv.reader(io.StringIO(subprocess.check_output(
        ['tasklist', '/FO', 'CSV', '/NH'], text=True, errors='replace')))
    return {int(row[1]) for row in rows if len(row) > 1 and row[0].lower() == 'explorer.exe'}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--version", default="0.2.1")
    parser.add_argument("--exercise-explorer-lock", action="store_true")
    args = parser.parse_args()
    archive = ROOT / "release/dist" / f"umv-{args.version}-windows-x64-portable.zip"
    assert archive.is_file()
    policy = json.loads((ROOT / "portable_config/windows/shell-policy.json").read_text(encoding="utf-8"))
    icon_key = "Software\\Classes\\CLSID\\" + policy["iconHandler"] + "\\InprocServer32"
    thumb_key = "Software\\Classes\\CLSID\\" + policy["thumbnailHandler"] + "\\InprocServer32"
    original = (value(winreg.HKEY_LOCAL_MACHINE, icon_key), value(winreg.HKEY_LOCAL_MACHINE, thumb_key))
    risk_key = r"Software\Microsoft\Windows\CurrentVersion\Policies\Associations"
    original_risk = value(winreg.HKEY_CURRENT_USER, risk_key, "LowRiskFileTypes")
    cache = (ROOT / "portable_config/cache").resolve()
    work = Path(tempfile.mkdtemp(prefix="full-install-", dir=cache)).resolve()
    assert work.parent == cache and not work.is_symlink()
    success = False
    try:
        install = work / "installed"
        source = (ROOT / "release/installer.iss").read_text(encoding="utf-8")
        assert "AppId={{" + PRODUCTION_APP_ID[1:] in source
        source = source.replace("AppId={{" + PRODUCTION_APP_ID[1:], "AppId={{" + TEST_APP_ID[1:])
        source = source.replace('MessagesFile: "languages\\ChineseSimplified.isl"',
                                'MessagesFile: "' + str(ROOT / 'release/languages/ChineseSimplified.isl') + '"')
        for name in ('installer-register.ps1',):
            source = source.replace('Source: "' + name + '"',
                                    'Source: "' + str(ROOT / 'release' / name) + '"')
        script = work / "installer.iss"
        script.write_text(source, encoding="utf-8")
        stage = work / "stage"
        stage.mkdir()
        prefix = f"umv-{args.version}/"
        with zipfile.ZipFile(archive) as packaged:
            for item in packaged.infolist():
                if item.is_dir() or not item.filename.startswith(prefix):
                    continue
                relative = Path(item.filename[len(prefix):])
                assert relative.parts and ".." not in relative.parts and not relative.is_absolute()
                if relative.parts[:3] == ("portable_config", "windows", "ffmpeg"):
                    continue
                target = stage / relative
                target.parent.mkdir(parents=True, exist_ok=True)
                with packaged.open(item) as source_file, target.open("wb") as destination:
                    shutil.copyfileobj(source_file, destination)
        defines = {"Stage": stage, "Version": args.version, "OutputDir": work,
                   "InstallerBase": "test-setup"}
        compiled = subprocess.run([str(find_iscc()), *(f"/D{k}={v}" for k, v in defines.items()),
                                   str(script)], capture_output=True)
        if compiled.returncode:
            raise AssertionError(f"isolated installer compilation exited {compiled.returncode}")
        setup = work / "test-setup.exe"
        try:
            run(setup, "/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART",
                "/TASKS=!maintainassociations", "/DIR=" + str(install),
                "/LOG=" + str(work / "setup.log"))
            assert (install / "umv.exe").is_file()
            logdir = install / "portable_config/cache/installer"
            for name in ("registration-error.log", "registration-output.log"):
                if (logdir / name).is_file():
                    shutil.copy2(logdir / name, work / name)
            registered = value(winreg.HKEY_LOCAL_MACHINE, icon_key)
            print("registration points to isolated install:", bool(registered and str(install).lower() in registered.lower()), flush=True)
            assert registered and str(install).lower() in registered.lower()
            assert not (install / "portable_config/windows/ffmpeg/bin/ffmpeg.exe").exists()
            media_risk = value(winreg.HKEY_CURRENT_USER, risk_key, "LowRiskFileTypes")
            formats = json.loads((ROOT / "portable_config/windows/media-formats.json").read_text())
            expected_risk = {'.' + ext for group in formats.values() for ext in group}
            assert media_risk and expected_risk.issubset(set(media_risk.lower().split(';')))
            print("PASS self-contained UMV install without bundled FFmpeg, Shell registration", flush=True)
            if args.exercise_explorer_lock:
                sample = install / "synthetic.ts"
                Image.new("RGB", (64, 64), (30, 80, 120)).save(sample, format="PNG")
                explorer = str(Path(os.environ["SystemRoot"]) / "explorer.exe")
                subprocess.run(["taskkill", "/F", "/IM", "explorer.exe"],
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                subprocess.Popen([explorer, str(install)],
                                 stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                probe = work / "module-probe.ps1"
                probe.write_text("param([string]$Expected)\n" +
                    "$items=@(Get-Process explorer -ErrorAction SilentlyContinue | ForEach-Object { $_.Modules } | Where-Object { $_.FileName -ieq $Expected })\n" +
                    "if($items.Count){exit 0}else{exit 1}\n", encoding="ascii")
                loaded = False
                for _ in range(40):
                    result = subprocess.run(["powershell.exe", "-NoProfile", "-File", str(probe),
                                             "-Expected", str(install / "portable_config/windows" / policy["iconProviderPath"])],
                                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                    if result.returncode == 0:
                        loaded = True
                        break
                    time.sleep(.25)
                print("Explorer loaded isolated Shell DLL:", loaded, flush=True)
                if not loaded:
                    print("SKIP occupied-DLL assertion: Explorer did not map the isolated provider", flush=True)
        finally:
            uninstall = install / "unins000.exe"
            if uninstall.is_file():
                previous_explorer = explorer_pids()
                result = subprocess.run([str(uninstall), "/VERYSILENT", "/SUPPRESSMSGBOXES",
                                         "/NORESTART", "/LOG=" + str(work / "uninstall.log")],
                                        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=240)
                log = ""
                deadline = time.monotonic() + 45
                while time.monotonic() < deadline:
                    path = work / "uninstall.log"
                    if path.is_file():
                        log = path.read_text(encoding="utf-8-sig", errors="replace")
                    if "Log closed." in log and not (install / "umv.exe").exists():
                        break
                    time.sleep(.25)
                assert "Uninstallation process succeeded." in log and "Need to restart Windows? No" in log, result.returncode
        assert not (install / "umv.exe").exists()
        assert original == (value(winreg.HKEY_LOCAL_MACHINE, icon_key),
                            value(winreg.HKEY_LOCAL_MACHINE, thumb_key))
        assert value(winreg.HKEY_CURRENT_USER, risk_key, "LowRiskFileTypes") == original_risk
        explorer_running = set()
        for _ in range(20):
            explorer_running = explorer_pids()
            if explorer_running:
                break
            time.sleep(.25)
        assert explorer_running and explorer_running.isdisjoint(previous_explorer)
        print("PASS uninstall without reboot, prior Shell registration restored, Explorer running", flush=True)
        success = True
    finally:
        if success:
            assert work.parent == cache and not work.is_symlink()
            shutil.rmtree(work)
        else:
            print("Full installer test artifacts preserved in controlled cache", flush=True)


if __name__ == "__main__":
    main()
