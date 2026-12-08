"""Render a numbered SVG app icon and embed it in the Windows player executable."""
from __future__ import annotations

import argparse
import ctypes
import hashlib
import json
import os
import shutil
import struct
import subprocess
import tempfile
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
SIZES = (16, 20, 24, 32, 40, 48, 64, 96, 128, 192, 256)
LANGUAGE = 1033
GROUP_NAME = "IDI_ICON1"  # Existing mpv Windows resource; replace its displayed group.


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def render(svg: Path, renderer: Path, directory: Path) -> list[bytes]:
    images = []
    for size in SIZES:
        target = directory / f"{size}.png"
        subprocess.run([str(renderer), "--width", str(size), str(svg), str(target)], check=True,
                       stdout=subprocess.DEVNULL)
        data = target.read_bytes()
        if not data.startswith(b"\x89PNG\r\n\x1a\n"):
            raise RuntimeError("SVG renderer did not produce PNG")
        images.append(data)
    return images


def icon_file(images: list[bytes]) -> bytes:
    header = struct.pack("<HHH", 0, 1, len(images))
    offset = 6 + 16 * len(images)
    entries = []
    for size, data in zip(SIZES, images):
        entries.append(struct.pack("<BBBBHHII", size % 256, size % 256, 0, 0,
                                   1, 32, len(data), offset))
        offset += len(data)
    return header + b"".join(entries) + b"".join(images)


def embed(executable: Path, images: list[bytes]) -> None:
    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel.BeginUpdateResourceW.argtypes = [ctypes.c_wchar_p, ctypes.c_bool]
    kernel.BeginUpdateResourceW.restype = ctypes.c_void_p
    kernel.UpdateResourceW.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p,
                                       ctypes.c_ushort, ctypes.c_void_p, ctypes.c_uint]
    kernel.UpdateResourceW.restype = ctypes.c_bool
    kernel.EndUpdateResourceW.argtypes = [ctypes.c_void_p, ctypes.c_bool]
    kernel.EndUpdateResourceW.restype = ctypes.c_bool
    handle = kernel.BeginUpdateResourceW(str(executable), False)
    if not handle:
        raise ctypes.WinError(ctypes.get_last_error())
    succeeded = False
    try:
        group = struct.pack("<HHH", 0, 1, len(images))
        for number, (size, data) in enumerate(zip(SIZES, images), 5000):
            payload = ctypes.create_string_buffer(data)
            if not kernel.UpdateResourceW(handle, ctypes.c_void_p(3), ctypes.c_void_p(number),
                                          LANGUAGE, payload, len(data)):
                raise ctypes.WinError(ctypes.get_last_error())
            group += struct.pack("<BBBBHHIH", size % 256, size % 256, 0, 0,
                                 1, 32, len(data), number)
        payload = ctypes.create_string_buffer(group)
        name = ctypes.c_wchar_p(GROUP_NAME)
        if not kernel.UpdateResourceW(handle, ctypes.c_void_p(14), ctypes.cast(name, ctypes.c_void_p),
                                      LANGUAGE, payload, len(group)):
            raise ctypes.WinError(ctypes.get_last_error())
        succeeded = True
    finally:
        if not kernel.EndUpdateResourceW(handle, not succeeded):
            raise ctypes.WinError(ctypes.get_last_error())


def build(index: int | None, verify: bool, *, icon_only: bool = False) -> None:
    selection = ROOT / "release" / "assets" / "app-icons" / "current.json"
    current = json.loads(selection.read_text(encoding="utf-8"))["index"]
    if index is None:
        index = current
    elif verify and index != current:
        raise RuntimeError("Selected icon index differs from release metadata")
    svg = ROOT / "release" / "assets" / "app-icons" / f"{index:02}.svg"
    renderer = ROOT / "portable_config" / "windows" / "resvg-0.50" / "resvg.exe"
    source = ROOT / "build/runtime/mpv.exe"
    destination = ROOT / "build/runtime/umv.exe"
    icon = ROOT / "portable_config" / "icons" / "app.ico"
    if not all(path.is_file() for path in (svg, renderer)) or (not icon_only and not source.is_file()):
        raise RuntimeError("App icon source, renderer, or verified native player is missing")
    with tempfile.TemporaryDirectory(prefix="umv-icon-") as temporary:
        folder = Path(temporary)
        images = render(svg, renderer, folder)
        generated_icon = folder / "app.ico"
        generated_icon.write_bytes(icon_file(images))
        if icon_only:
            os.replace(generated_icon, icon)
            selection.write_text(json.dumps({"index": index}) + "\n", encoding="utf-8")
            return
        generated_exe = folder / "umv.exe"
        shutil.copy2(source, generated_exe)
        embed(generated_exe, images)
        if verify:
            if not icon.is_file() or digest(icon) != digest(generated_icon):
                raise RuntimeError("Packaged app.ico does not match the selected SVG")
            if not destination.is_file() or digest(destination) != digest(generated_exe):
                raise RuntimeError("umv.exe does not match the verified player and selected icon")
        else:
            os.replace(generated_icon, icon)
            os.replace(generated_exe, destination)
            if index != current:
                selection.write_text(json.dumps({"index": index}) + "\n", encoding="utf-8")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--index", type=int, help="Numbered icon to use for this feature release")
    parser.add_argument("--verify", action="store_true", help="Check committed icon and EXE against source")
    options = parser.parse_args()
    build(options.index, options.verify)
