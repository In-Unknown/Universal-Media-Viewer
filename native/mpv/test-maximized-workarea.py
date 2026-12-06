"""The native maximized client, rather than its outer border, fills rcWork."""
import argparse
import ctypes as c
import sys
from ctypes import wintypes as w
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "portable_config/tests"))
from player_session import Player
from window_capture import window

class MONITORINFO(c.Structure):
    _fields_ = [("cbSize", w.DWORD), ("rcMonitor", w.RECT),
                ("rcWork", w.RECT), ("dwFlags", w.DWORD)]

user = c.WinDLL("user32", use_last_error=True)
user.MonitorFromWindow.argtypes = [w.HWND, w.DWORD]
user.MonitorFromWindow.restype = w.HMONITOR
user.GetMonitorInfoW.argtypes = [w.HMONITOR, c.POINTER(MONITORINFO)]
user.GetMonitorInfoW.restype = w.BOOL
user.GetClientRect.argtypes = [w.HWND, c.POINTER(w.RECT)]
user.GetClientRect.restype = w.BOOL
user.ClientToScreen.argtypes = [w.HWND, c.POINTER(w.POINT)]
user.ClientToScreen.restype = w.BOOL

def geometry(hwnd):
    info = MONITORINFO(); info.cbSize = c.sizeof(info)
    client = w.RECT(); origin = w.POINT()
    assert user.GetMonitorInfoW(user.MonitorFromWindow(hwnd, 2), c.byref(info))
    assert user.GetClientRect(hwnd, c.byref(client))
    assert user.ClientToScreen(hwnd, c.byref(origin))
    area = info.rcWork
    return ((origin.x, origin.y, origin.x + client.right, origin.y + client.bottom),
            (area.left, area.top, area.right, area.bottom))

def covers_work_area(hwnd):
    client, work = geometry(hwnd)
    return client == work

out = ROOT / "portable_config/cache/native-build/maximized-workarea-test"
out.mkdir(parents=True, exist_ok=True)
media = out / "synthetic.png"
Image.new("RGB", (320, 200), (35, 65, 95)).save(media)
parser = argparse.ArgumentParser()
parser.add_argument("--baseline", action="store_true", help="Report the deployed executable without asserting")
args = parser.parse_args()
exe = ROOT / "build/runtime/mpv.exe" if args.baseline else ROOT / "build/native/core-scene-build-runtime/mpv.exe"
with Player(out, executable=exe, geometry="800x600+20+20",
            extra_args=["--viewer-scenes=yes", "--gpu-api=d3d11", "--vo=gpu-next",
                        "--msg-level=vo/gpu-next/d3d11=v",
                        str(media)]) as player:
    hwnd = player.wait(lambda: window(player.proc.pid))
    player.wait(lambda: player.cmd("viewer-scene-status")["window-shown"])
    player.cmd("viewer-window-target", "maximized")
    player.wait(lambda: player.prop("window-maximized") is True)
    if args.baseline:
        print("BASELINE_GEOMETRY", geometry(hwnd))
    else:
        print("CANDIDATE_GEOMETRY", geometry(hwnd))
        player.wait(lambda: covers_work_area(hwnd))
    player.cmd("viewer-window-target", "normal")
    player.wait(lambda: player.prop("window-maximized") is False)
    player.cmd("viewer-window-target", "maximized")
    if args.baseline:
        print("BASELINE_REMAXIMIZED_GEOMETRY", geometry(hwnd))
    else:
        player.wait(lambda: covers_work_area(hwnd))
if not args.baseline:
    log = (out / "player.log").read_text(encoding="utf-8", errors="replace")
    assert "Failed to query swap chain's output information" not in log, "Lost display output on a desktop composition chain"
    assert "Queried output:" in log, "Missing DXGI display depth and color space"
    print("PASS maximized client covers monitor work area through UI target and after restore")
