"""Build verified portable/source ZIPs and an Inno Setup installer, then optionally upload."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
import zipfile
from datetime import datetime, timezone
from pathlib import Path, PurePosixPath
import release_cleanup

ROOT = Path(__file__).resolve().parents[1]
DIST = ROOT / "release" / "dist"
RUNTIME = ROOT / "build/runtime"
EXCLUDE_SOURCE_SUFFIXES = {
    ".exe", ".dll", ".com", ".lib", ".a", ".o", ".obj", ".pdb",
    ".ilk", ".pyc", ".zip", ".7z", ".rar", ".msi", ".msix",
    ".pdf", ".cur", ".ttf", ".otf", ".dat",
}
EXCLUDE_RUNTIME_SUFFIXES = {".rc", ".c", ".cpp", ".h", ".cs", ".o", ".obj", ".pdb", ".ilk", ".lib", ".a", ".po", ".ps", ".upp", ".rst"}
FFMPEG_REL = PurePosixPath("portable_config/windows/ffmpeg")
DOCUMENT_REL = PurePosixPath("portable_config/windows/document-codecs")
VECTOR_REL = PurePosixPath("portable_config/windows/vector-runtime")


def git(*args: str) -> str:
    return subprocess.check_output(["git", *args], cwd=ROOT, text=True).strip()


def tracked_paths() -> set[PurePosixPath]:
    data = subprocess.check_output(["git", "ls-files", "-z"], cwd=ROOT)
    paths = {PurePosixPath(os.fsdecode(item)) for item in data.split(b"\0") if item}
    deleted = subprocess.check_output(["git", "ls-files", "-z", "--deleted"], cwd=ROOT)
    paths.difference_update(PurePosixPath(os.fsdecode(item)) for item in deleted.split(b"\0") if item)
    # Include the release recipe in a local build before its first commit.
    paths.update(PurePosixPath("release") / name for name in
                 ("build_release.py", "run_dev.py", "installer.iss", "README.md", "languages/ChineseSimplified.isl"))
    paths.update(PurePosixPath(name) for name in (
        "native/updater/Updater.cs", "native/updater/build.py", "native/updater/test_updater.py",
        "native/menu/build.py", "portable_config/tests/menu-frame-sync.py",
        "portable_config/scripts/viewer-update.lua", "portable_config/windows/uninstall-portable.ps1",
        "portable_config/icons/update-download.svg", "portable_config/script-modules/viewer-update-icon.lua"))
    return paths


def readme_screenshot(path: PurePosixPath) -> bool:
    return path.parent == PurePosixPath(".docs/screenshots") and path.suffix.lower() == ".webp"


def source_path(path: PurePosixPath) -> bool:
    parts = path.parts
    if not parts or parts[0] == "task-records" or parts[:2] == ("release", "dist"):
        return False
    if parts[:2] in (("portable_config", "cache"), ("portable_config", "watch_later")):
        return False
    if parts[:2] == ("src", "core"):
        return True
    if path.suffix.lower() in EXCLUDE_SOURCE_SUFFIXES:
        return False
    if path.suffix.lower() in {".png", ".ico", ".jpg", ".jpeg", ".webp"}:
        return parts[:2] == ("portable_config", "icons") or readme_screenshot(path)
    return True


def runtime_path(path: PurePosixPath) -> bool:
    if path == PurePosixPath("LICENSE"):
        return True
    if readme_screenshot(path):
        return True
    parts = path.parts
    if not parts or parts[0] in {"native", "task-records", "release"}:
        return False
    if len(parts) == 1:
        return path.name not in {"AGENTS.md", "mpv.exe", "mpv.com", "mpv-register.bat", "mpv-unregister.bat"} and path.suffix.lower() in {".exe", ".dll", ".com", ".bat", ".md"}
    if parts[0] != "portable_config" or len(parts) < 2:
        return False
    if parts[1] in {"cache", "tests", "watch_later"}:
        return False
    if path.suffix.lower() in {".c", ".cpp", ".h", ".cs"}:
        return False
    if parts[1] == "icons" and path.suffix.lower() in {".py", ".cjs"}:
        return False
    if parts[1] == "windows":
        if path.parent == PurePosixPath("portable_config/windows/resvg-shell") and path.match("unins*"):
            return False
        if len(parts) > 2 and parts[2] == "ffmpeg-headers":
            return False
        if path.suffix.lower() in EXCLUDE_RUNTIME_SUFFIXES:
            return False
        if path.name.startswith(("build-", "test-")) and path.suffix.lower() in {".py", ".ps1"}:
            return False
    if path.suffix.lower() in {".pyc", ".obj", ".pdb", ".ilk"}:
        return False
    return path.name != "VIEWER-ARCHITECTURE.md"


POPUP = PurePosixPath("portable_config/script-modules/viewer-menu-raster.dll")


def build_popup():
    compiler = Path(os.environ.get("MSYS2_ROOT", "C:/msys64")) / "mingw64/bin/gcc.exe"
    output = RUNTIME / POPUP
    output.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run([str(compiler), "-O2", "-shared", "-Wall", "-Werror",
                    str(ROOT / POPUP.with_suffix(".c")), "-lass", "-lgdi32", "-luser32", "-ldwmapi",
                    "-o", str(output)], check=True)


def local_file(path: PurePosixPath) -> Path:
    if path == PurePosixPath("umv-standby.exe"):
        return RUNTIME / "umv.exe"
    if path == POPUP:
        return RUNTIME / path
    candidate = (RUNTIME if len(path.parts) == 1 and path.suffix.lower() in {".exe", ".dll", ".com"} else ROOT).joinpath(*path.parts)
    if not candidate.is_file() or release_cleanup.linked(candidate):
        raise RuntimeError(f"Missing or linked release input: {path}")
    return candidate


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def verified_media_tools() -> set[PurePosixPath]:
    manifest = json.loads((ROOT / "portable_config/windows/media-tools.json").read_text(encoding="utf-8"))
    paths = set()
    for entry in manifest["files"]:
        rel = FFMPEG_REL / "bin" / entry["name"]
        file = local_file(rel)
        if file.stat().st_size != entry["bytes"] or sha256(file).lower() != entry["sha256"].lower():
            raise RuntimeError("Pinned media tool hash mismatch; run ensure-media-tools.ps1")
        paths.add(rel)
    for name in ("LICENSE", "README.txt"):
        paths.add(FFMPEG_REL / name)
    return paths


def verified_document_runtime() -> set[PurePosixPath]:
    """Keep Ghostscript's .ps programs, which the generic source filter excludes."""
    manifest_rel = DOCUMENT_REL / "runtime.json"
    manifest = json.loads(local_file(manifest_rel).read_text(encoding="utf-8"))
    paths = {manifest_rel}
    for entry in manifest["files"]:
        name = PurePosixPath(entry["name"])
        if name.is_absolute() or ".." in name.parts or not name.parts:
            raise RuntimeError("Invalid document runtime path")
        rel = DOCUMENT_REL / name
        file = local_file(rel)
        if file.stat().st_size != entry["bytes"] or sha256(file).lower() != entry["sha256"].lower():
            raise RuntimeError("Document runtime hash mismatch: " + str(rel))
        paths.add(rel)
    return paths


def verified_vector_runtime() -> set[PurePosixPath]:
    manifest_rel = VECTOR_REL / "worker-runtime.json"
    manifest = json.loads(local_file(manifest_rel).read_text(encoding="utf-8"))
    paths = {manifest_rel}
    for entry in manifest["files"]:
        name = PurePosixPath(entry["name"])
        if name.is_absolute() or ".." in name.parts or len(name.parts) != 1:
            raise RuntimeError("Invalid vector runtime path")
        rel = VECTOR_REL / name
        file = local_file(rel)
        if file.stat().st_size != entry["bytes"] or sha256(file).lower() != entry["sha256"].lower():
            raise RuntimeError("Vector runtime hash mismatch: " + str(rel))
        paths.add(rel)
    return paths


def validate_runtime(paths: set[PurePosixPath]) -> None:
    required = {
        PurePosixPath("umv.exe"), PurePosixPath("umv-updater.exe"), PurePosixPath("portable_config/icons/app.ico"),
        PurePosixPath("portable_config/scripts/viewer-update.lua"),
        PurePosixPath("portable_config/icons/update-download.svg"),
        PurePosixPath("portable_config/script-modules/viewer-update-icon.lua"),
        PurePosixPath("portable_config/windows/uninstall-portable.ps1"),
        PurePosixPath("portable_config/mpv.conf"),
        PurePosixPath("portable_config/scripts/viewer-dependencies.lua"),
        PurePosixPath("portable_config/scripts/viewer-association-maintenance.lua"),
        PurePosixPath("portable_config/windows/ensure-media-tools.ps1"),
        PurePosixPath("portable_config/windows/media-download.ps1"),
        PurePosixPath("portable_config/windows/install-shell.ps1"),
        PurePosixPath("portable_config/windows/explorer-alert-policy.ps1"),
        PurePosixPath("portable_config/windows/portable-cleanup.ps1"),
        PurePosixPath("portable_config/windows/portable-cleanup.js"),
        PurePosixPath("portable_config/windows/install-association-guard.ps1"),
        PurePosixPath("portable_config/windows/uninstall-runtime.ps1"),
        PurePosixPath("portable_config/windows/media-association-guard.exe"),
        PurePosixPath("portable_config/windows/set-default-associations.ps1"),
        PurePosixPath("portable_config/windows/third-party/ps-sfta/SFTA.ps1"),
        PurePosixPath("portable_config/windows/install-media-source.ps1"),
        PurePosixPath("portable_config/windows/cover-worker.exe"),
        PurePosixPath("portable_config/windows/document-codecs/viewer-document-codecs.exe"),
        PurePosixPath("portable_config/windows/document-codecs/gswin64c.exe"),
        PurePosixPath("portable_config/windows/document-codecs/runtime.json"),
        PurePosixPath("portable_config/windows/vector-runtime/viewer-vector-worker.exe"),
        PurePosixPath("portable_config/windows/vector-runtime/worker-runtime.json"),
    }
    policy = json.loads((ROOT / "portable_config/windows/shell-policy.json").read_text(encoding="utf-8"))
    required.update(PurePosixPath("portable_config/windows") / policy[key] for key in
                    ("iconProviderPath", "thumbnailProviderPath", "svgProviderPath"))
    required.add(PurePosixPath("portable_config/windows/Icaros-3.3.6/64-bit/IcarosThumbnailProvider.dll"))
    missing = required - paths
    if missing:
        raise RuntimeError("Required runtime files absent: " + ", ".join(map(str, sorted(missing))))
    for rel in required:
        file = local_file(rel)
        if file.suffix.lower() in {".exe", ".dll"} and file.open("rb").read(2) != b"MZ":
            raise RuntimeError(f"Not a Windows executable: {rel}")


def stage_files(stage: Path, paths: set[PurePosixPath], version: str, commit: str, clean: bool) -> None:
    manifest = {"version": version, "base_commit": commit, "working_tree_clean": clean, "files": {}}
    for rel in sorted(paths):
        source = local_file(rel)
        destination = stage.joinpath(*rel.parts)
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source, destination)
        manifest["files"][str(rel)] = {"bytes": source.stat().st_size, "sha256": sha256(source)}
    (stage / "RELEASE-MANIFEST.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def make_zip(stage: Path, destination: Path, prefix: str, epoch: int) -> None:
    stamp = datetime.fromtimestamp(max(epoch, 315532800), timezone.utc)
    date_time = (min(stamp.year, 2107), stamp.month, stamp.day, stamp.hour, stamp.minute, stamp.second)
    with zipfile.ZipFile(destination, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=6, allowZip64=True) as archive:
        for file in sorted(stage.rglob("*")):
            if not file.is_file():
                continue
            rel = file.relative_to(stage).as_posix()
            info = zipfile.ZipInfo(prefix + "/" + rel, date_time=date_time)
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = 0o644 << 16
            with file.open("rb") as source, archive.open(info, "w", force_zip64=True) as output:
                shutil.copyfileobj(source, output, 1024 * 1024)


def find_iscc() -> Path:
    candidates = [os.environ.get("ISCC_PATH"), shutil.which("ISCC.exe"), shutil.which("iscc")]
    for parent in (os.environ.get("LOCALAPPDATA"), os.environ.get("ProgramFiles(x86)"), os.environ.get("ProgramFiles")):
        if parent:
            candidates.append(str(Path(parent) / "Programs" / "Inno Setup 6" / "ISCC.exe"))
            candidates.append(str(Path(parent) / "Inno Setup 6" / "ISCC.exe"))
    for candidate in candidates:
        if candidate and Path(candidate).is_file():
            return Path(candidate)
    raise RuntimeError("Inno Setup 6 is required (winget install --id JRSoftware.InnoSetup -e)")


def prepare_native_runtime() -> None:
    """Incremental compile from tracked sources; reuse integration evidence only for identical artifacts."""
    subprocess.run(["powershell.exe", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File",
                    str(ROOT / "native/mpv/build-core.ps1")], cwd=ROOT, check=True)
    sys.path.insert(0, str(ROOT / "native/mpv"))
    from runtime_artifact import validate
    try:
        validate()
    except (OSError, ValueError, KeyError, RuntimeError):
        test_python = os.environ.get("UMV_TEST_PYTHON", sys.executable)
        subprocess.run([test_python, str(ROOT / "native/mpv/verify-runtime.py")], cwd=ROOT, check=True)
    subprocess.run([sys.executable, str(ROOT / "native/mpv/deploy-runtime.py")], cwd=ROOT, check=True)


def verify_build_paths(files: list[Path]) -> None:
    """Catch paths from debug data, wide C assertions and Rust panic locations."""
    prefixes = {value for path in (ROOT, Path.home()) for value in (str(path), path.as_posix())}
    needles = {prefix.lower().encode(encoding) for prefix in prefixes
               for encoding in ("utf-8", "utf-16-le")}
    for file in files:
        data = file.read_bytes().lower()
        if any(needle in data for needle in needles):
            raise RuntimeError(f"Local build path embedded in {file.name}")


def validate_native_build() -> str:
    """Publishing must use the currently verified native runtime, not a stale EXE."""
    subprocess.run([sys.executable, str(ROOT / "release/build_app_icon.py"), "--verify"],
                   cwd=ROOT, check=True)
    sys.path.insert(0, str(ROOT / "native/mpv"))
    from runtime_artifact import validate
    manifest = validate()
    for entry in manifest["files"]:
        if sha256(RUNTIME / entry["name"]) != entry["sha256"]:
            raise RuntimeError("Staged runtime differs from verified core")
    return "tracked-source-native-build"


def installer(stage: Path, output: Path, version: str, base: str) -> Path:
    iscc = find_iscc()
    template = ROOT / "release/installer.iss"
    defines = {"Stage": str(stage), "Version": version, "OutputDir": str(output),
               "InstallerBase": base}
    manifest = json.loads((stage / "portable_config/windows/media-tools.json").read_text(encoding="utf-8"))
    sizes = {entry["name"]: entry["bytes"] for entry in manifest["files"]}
    defines.update(FFmpegSize=str(sizes["ffmpeg.exe"]), FFprobeSize=str(sizes["ffprobe.exe"]))
    command = [str(iscc), *(f"/D{key}={value}" for key, value in defines.items()), str(template)]
    compile_result = subprocess.run(command, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    if compile_result.returncode:
        raise RuntimeError("Inno Setup compilation failed:\n" + compile_result.stdout.decode(errors="replace")[-2400:])
    result = output / (base + ".exe")
    if not result.is_file() or result.stat().st_size < 1024 * 1024:
        raise RuntimeError("Inno Setup did not create the installer")
    return result


def api(method: str, url: str, token: str, data: bytes | None = None, content_type: str = "application/json") -> dict:
    headers = {"Authorization": f"Bearer {token}", "Accept": "application/vnd.github+json",
               "X-GitHub-Api-Version": "2022-11-28", "User-Agent": "umv-release/1"}
    if data is not None:
        headers["Content-Type"] = content_type
    request = urllib.request.Request(url, data=data, method=method, headers=headers)
    for attempt in range(4):
        try:
            with urllib.request.urlopen(request, timeout=120) as response:
                body = response.read()
                return json.loads(body) if body else {}
        except urllib.error.HTTPError as exc:
            if exc.code not in {429, 500, 502, 503, 504} or attempt == 3:
                raise RuntimeError(f"GitHub API {method} returned HTTP {exc.code}") from exc
        except urllib.error.URLError as exc:
            if attempt == 3:
                raise RuntimeError("GitHub API connection failed") from exc
        time.sleep(2 ** attempt)
    raise AssertionError("unreachable")


class UploadProgress:
    """Report bytes handed to the HTTPS uploader without buffering the package."""
    def __init__(self, stream, path):
        self.stream = stream
        self.name = path.name
        self.size = path.stat().st_size
        self.sent = 0
        self.last_report = time.monotonic()
        self.complete_reported = False

    def read(self, size=-1):
        data = self.stream.read(size)
        self.sent += len(data)
        now = time.monotonic()
        complete = self.sent == self.size
        if (now - self.last_report >= 10 or complete) and not self.complete_reported:
            print(f"Uploading {self.name}: {self.sent / 1048576:.1f}/{self.size / 1048576:.1f} MiB", flush=True)
            self.last_report = now
            self.complete_reported = complete
        return data


def upload_asset(url: str, token: str, path: Path) -> None:
    target = urllib.parse.urlsplit(url)
    if target.scheme != "https" or target.hostname != "uploads.github.com":
        raise RuntimeError("Unexpected GitHub release upload host")
    for attempt in range(3):
        try:
            with path.open("rb") as stream:
                request = urllib.request.Request(url, data=UploadProgress(stream, path), method="POST", headers={
                    "Authorization": "Bearer " + token,
                    "Accept": "application/vnd.github+json",
                    "X-GitHub-Api-Version": "2022-11-28",
                    "Content-Type": "application/octet-stream",
                    "Content-Length": str(path.stat().st_size),
                    "User-Agent": "umv-release/1",
                })
                with urllib.request.urlopen(request, timeout=240) as response:
                    response.read()
                    if response.status in {200, 201}:
                        return
                    raise RuntimeError(f"GitHub asset upload returned HTTP {response.status}")
        except urllib.error.HTTPError as exc:
            if exc.code not in {429, 500, 502, 503, 504}:
                raise RuntimeError(f"GitHub asset upload returned HTTP {exc.code}") from exc
        except (OSError, urllib.error.URLError) as exc:
            if attempt == 2:
                raise RuntimeError("GitHub asset upload connection failed") from exc
        time.sleep(2 ** attempt)
    raise RuntimeError("GitHub asset upload failed after retries")


def github_token() -> str:
    token = os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN")
    if token:
        return token
    environment = os.environ.copy()
    environment["GIT_TERMINAL_PROMPT"] = "0"
    environment["GCM_INTERACTIVE"] = "never"
    result = subprocess.run(["git", "credential", "fill"], cwd=ROOT,
                            input="protocol=https\nhost=github.com\n\n", capture_output=True,
                            text=True, timeout=15, env=environment)
    if result.returncode:
        raise RuntimeError("GitHub credential manager has no noninteractive credential")
    values = dict(line.split("=", 1) for line in result.stdout.splitlines() if "=" in line)
    if not values.get("password"):
        raise RuntimeError("GitHub credential manager returned no token")
    return values["password"]


def repository() -> str:
    remote = git("config", "--get", "remote.origin.url")
    match = re.search(r"github\.com[:/]([^/]+/[^/]+?)(?:\.git)?$", remote)
    if not match:
        raise RuntimeError("origin is not a GitHub repository; pass --repo owner/name")
    return match.group(1)


def validate_powershell_scripts() -> None:
    check = ROOT / "release/check-powershell.ps1"
    result = subprocess.run(["powershell.exe", "-NoProfile", "-NonInteractive",
                             "-ExecutionPolicy", "Bypass", "-File", str(check)],
                            cwd=ROOT, capture_output=True, text=True)
    if result.returncode:
        raise RuntimeError("Windows PowerShell syntax check failed: " + result.stderr.strip())


def upload(repo: str, tag: str, commit: str, assets: list[Path], publish: bool, notes: str = "", *, prerelease: bool = False) -> list[dict]:
    token = github_token()
    base = f"https://api.github.com/repos/{repo}/releases"
    release = None
    try:
        release = api("GET", base + "/tags/" + urllib.parse.quote(tag, safe=""), token)
    except RuntimeError as exc:
        if "HTTP 404" not in str(exc):
            raise
        # GitHub's tag endpoint can omit draft releases. Check drafts before
        # creating a new release for the same tag.
        page = 1
        while release is None:
            candidates = api("GET", base + f"?per_page=100&page={page}", token)
            release = next((item for item in candidates if item.get("tag_name") == tag), None)
            if release is not None or len(candidates) < 100:
                break
            page += 1
    if release is None:
        body = ("Windows x64 发布包。\n\n"
                "- 便携版：下载 `*-portable.zip`，解压后运行 `umv.exe`；启动后后台维护当前用户的文件关联。删除主程序后，守护程序会清理仍由该目录拥有的注册项并退出。\n"
                "- 安装版：下载 `*-setup.exe`，使用中文向导选择位置；默认启用文件关联维护，卸载时停止进程并处理资源管理器占用的文件。\n"
                "- AI：PDF 兼容型按视窗矢量重绘；PostScript 型 AI/EPS 使用完整打包的 Ghostscript 运行时。\n"
                "- `*-source.zip` 为单独整理的源码包；`SHA256SUMS.txt` 用于校验下载。\n\n"
                "安装向导在安装期间准备并校验 FFmpeg 和 ffprobe；便携版已内置。若 Windows 拒绝修改受保护的默认应用，请在系统设置中手动选择。")
        payload = {"tag_name": tag, "target_commitish": commit, "name": tag, "draft": True, "prerelease": prerelease,
                   "body": (notes.strip() + "\n\n" + body).strip()}
        release = api("POST", base, token, json.dumps(payload).encode("utf-8"))
    if release.get("draft") and release.get("target_commitish") != commit:
        release = api("PATCH", base + "/" + str(release["id"]), token,
                      json.dumps({"target_commitish": commit}).encode("utf-8"))
    assets_api = base + "/" + str(release["id"]) + "/assets?per_page=100"
    existing = {item["name"]: item for item in api("GET", assets_api, token)}
    upload_url = release["upload_url"].split("{", 1)[0]
    hashes = {path.name: "sha256:" + sha256(path) for path in assets}
    for path in assets:
        prior = existing.get(path.name)
        if prior:
            if prior.get("state") == "uploaded" and prior.get("digest") == hashes[path.name]:
                continue
            # An interrupted GitHub upload can leave an empty starter in our draft.
            if release.get("draft") and prior.get("state") == "starter" and prior.get("size") == 0:
                api("DELETE", base + "/assets/" + str(prior["id"]), token)
            else:
                raise RuntimeError("Release already has a different asset: " + path.name)
        upload_asset(upload_url + "?" + urllib.parse.urlencode({"name": path.name}), token, path)
        print("Uploaded", path.name, flush=True)
    remote = api("GET", assets_api, token)
    received = {item["name"]: item.get("digest") for item in remote if item.get("state") == "uploaded"}
    if any(received.get(name) != digest for name, digest in hashes.items()):
        raise RuntimeError("GitHub asset hashes differ from the local build")
    if publish and release.get("draft"):
        settings = {"draft": False, "prerelease": prerelease, "make_latest": "false" if prerelease else "true"}
        release = api("PATCH", base + "/" + str(release["id"]), token, json.dumps(settings).encode())
    if publish and release.get("draft"):
        raise RuntimeError("GitHub release is still a draft")
    print("Release:", release["html_url"])
    return remote


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--version", help="Release version, e.g. 1.0.0")
    parser.add_argument("--output", type=Path, default=DIST)
    parser.add_argument("--force", action="store_true", help="Overwrite local artifacts")
    parser.add_argument("--upload", action="store_true", help="Upload artifacts to a GitHub Release")
    parser.add_argument("--publish", action="store_true", help="Publish instead of leaving a draft release")
    parser.add_argument("--tag", help="GitHub release tag; defaults to v<version>")
    parser.add_argument("--repo", help="GitHub owner/name; defaults to origin")
    args = parser.parse_args()
    if args.publish and not args.upload:
        parser.error("--publish requires --upload")
    if args.upload and not args.version:
        parser.error("Specify --version for a GitHub Release")
    commit = git("rev-parse", "HEAD")
    version = args.version or ("dev-" + commit[:10])
    if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._+-]{0,63}", version):
        parser.error("Version contains unsupported characters")
    if args.upload and git("status", "--porcelain"):
        parser.error("Commit all source changes before uploading a release")
    # Full-config core checks load the popup DLL from build/runtime.
    build_popup()
    subprocess.run([sys.executable, str(ROOT / "native/updater/build.py")], check=True, cwd=ROOT)
    prepare_native_runtime()
    print("Native provenance:", validate_native_build())
    validate_powershell_scripts()
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    base = f"umv-{version}-windows-x64"
    portable = output / (base + "-portable.zip")
    setup = output / (base + "-setup.exe")
    source_zip = output / (f"umv-{version}-source.zip")
    sums = output / "SHA256SUMS.txt"
    artifacts = [portable, setup, source_zip, sums]
    if not args.force and any(path.exists() for path in artifacts):
        parser.error("Output already exists; use --force to replace local artifacts")
    tracked = tracked_paths()
    tracked.add(PurePosixPath("LICENSE"))
    tracked.update((POPUP.with_suffix(".c"), POPUP.with_name("viewer-menu-drawing.lua")))
    runtime = {path for path in tracked if runtime_path(path)}
    runtime.update(PurePosixPath(file.name) for file in RUNTIME.glob("*.dll") if file.is_file())
    runtime.update((PurePosixPath("umv.exe"), PurePosixPath("umv-standby.exe"), PurePosixPath("umv-updater.exe"), POPUP))
    runtime.update(verified_media_tools())
    runtime.update(verified_document_runtime())
    runtime.update(verified_vector_runtime())
    validate_runtime(runtime)
    verify_build_paths([local_file(PurePosixPath(name)) for name in ("umv.exe", "umv-standby.exe", "subrandr-0.dll")])
    source = {path for path in tracked if source_path(path)}
    for path in source:
        file = local_file(path)
        if file.open("rb").read(2) == b"MZ":
            raise RuntimeError(f"Compiled executable found in source export: {path}")
    epoch = int(git("show", "-s", "--format=%ct", "HEAD"))
    clean = not bool(git("status", "--porcelain"))
    with tempfile.TemporaryDirectory(prefix="stage-", dir=output) as temporary:
        work = Path(temporary)
        runtime_stage, installer_stage, source_stage = work / "runtime", work / "installer", work / "source"
        runtime_stage.mkdir(); installer_stage.mkdir(); source_stage.mkdir()
        stage_files(runtime_stage, runtime, version, commit, clean)
        installer_runtime = runtime - {FFMPEG_REL / 'bin' / name for name in ('ffmpeg.exe', 'ffprobe.exe')}
        stage_files(installer_stage, installer_runtime, version, commit, clean)
        # The wizard installs the same runtime, including the two externally verified binaries.
        shutil.copyfile(runtime_stage / "RELEASE-MANIFEST.json", installer_stage / "RELEASE-MANIFEST.json")
        (runtime_stage / "INSTALLATION.json").write_text('{"kind":"portable"}\n', encoding="utf-8")
        (installer_stage / "INSTALLATION.json").write_text('{"kind":"installer"}\n', encoding="utf-8")
        stage_files(source_stage, source, version, commit, clean)
        make_zip(runtime_stage, portable, f"umv-{version}", epoch)
        make_zip(source_stage, source_zip, f"umv-{version}-source", epoch)
        built = installer(installer_stage, output, version, setup.stem)
        assert built == setup
    sums.write_text("".join(f"{sha256(path)}  {path.name}\n" for path in artifacts[:-1]), encoding="ascii")
    for path in artifacts:
        print(path.name, path.stat().st_size, "bytes")
    if args.upload:
        assets = upload(args.repo or repository(), args.tag or "v" + version, commit, artifacts, args.publish)
        release_cleanup.uploaded(output, version, assets)
        release_cleanup.cleanup(output, version, ROOT / "release/local-deployment.json")


if __name__ == "__main__":
    main()
