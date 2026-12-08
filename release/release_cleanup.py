"""Remove local release downloads once upload and local deployment agree."""
import hashlib
import json
import os
import re
import tempfile
import stat
from pathlib import Path


def linked(path):
    try:
        info = path.lstat()
    except FileNotFoundError:
        return False
    return stat.S_ISLNK(info.st_mode) or bool(getattr(info, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT)


def filenames(version):
    if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._+-]*", version):
        raise ValueError("Invalid release version")
    base = f"umv-{version}"
    return (base + "-windows-x64-portable.zip", base + "-windows-x64-setup.exe",
            base + "-source.zip", "SHA256SUMS.txt")


def uploaded(output, version, assets):
    names = filenames(version)
    hashes = {a["name"]: a.get("digest") for a in assets
              if a["name"] in names and a.get("state") == "uploaded"}
    if any(not re.fullmatch(r"sha256:[0-9a-f]{64}", hashes.get(n) or "") for n in names):
        raise ValueError("Missing uploaded asset or GitHub SHA-256; local packages retained")
    receipt = output / f".uploaded-{version}.json"
    write_json(receipt, {n: hashes[n][7:] for n in names})


def write_json(path, data):
    with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False, encoding="utf8") as f:
        json.dump(data, f, ensure_ascii=False)
    try:
        os.replace(f.name, path)
    finally:
        Path(f.name).unlink(missing_ok=True)


def cleanup(output, version, deployment):
    portable, *others = filenames(version)
    receipt = output / f".uploaded-{version}.json"
    if not receipt.is_file() or not deployment.is_file():
        return
    state = json.loads(deployment.read_text(encoding="utf8"))
    hashes = json.loads(receipt.read_text(encoding="utf8"))
    if state["version"] != version or state["archive_sha256"] != hashes[portable]:
        return
    removed = 0
    for name in [portable, *others]:
        path = output / name
        if not path.is_file() or path.is_symlink():
            continue
        with path.open("rb") as f:
            matches = hashlib.file_digest(f, "sha256").hexdigest() == hashes[name]
            size = os.fstat(f.fileno()).st_size
        if matches:
            path.unlink()
            removed += size
    receipt.unlink()
    print(f"Released {removed / 1048576:.1f} MiB of local release packages.")
