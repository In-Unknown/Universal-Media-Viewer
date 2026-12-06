"""Check the order of Windows foreground and show events on the first reveal."""
import ctypes as c,subprocess,sys,time
from ctypes import wintypes as wt
from pathlib import Path
from PIL import Image
ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/'portable_config/tests'))
from window_capture import window
out=ROOT/'portable_config/cache/native-build/focus-test';out.mkdir(parents=True,exist_ok=True)
source=out/'synthetic.png';Image.new('RGB',(320,240),(45,65,85)).save(source)
exe=ROOT/'build/native/core-scene-build-runtime/mpv.exe'
user32=c.windll.user32
foreground, show = 0x0003, 0x8002
callback_type = c.WINFUNCTYPE(None, wt.HANDLE, wt.DWORD, wt.HWND, wt.LONG,
                              wt.LONG, wt.DWORD, wt.DWORD)
user32.SetWinEventHook.argtypes = [wt.DWORD, wt.DWORD, wt.HMODULE, callback_type,
                                   wt.DWORD, wt.DWORD, wt.DWORD]
user32.SetWinEventHook.restype = wt.HANDLE
user32.UnhookWinEvent.argtypes = [wt.HANDLE]
user32.GetForegroundWindow.restype = wt.HWND

for setting, minimized in [('open', False), ('never', False), ('open', True)]:
    events = []
    proc = None

    @callback_type
    def on_event(hook, event, hwnd, object_id, child_id, thread_id, timestamp):
        if not proc or not hwnd or object_id or child_id or event not in (foreground, show):
            return
        pid = wt.DWORD()
        user32.GetWindowThreadProcessId(hwnd, c.byref(pid))
        if pid.value == proc.pid:
            events.append((hwnd, event))

    # Install before Popen. Events delivered to this thread stay in order even
    # if both transitions happened before the first polling sample.
    hook = user32.SetWinEventHook(foreground, show, None, on_event, 0, 0, 0)
    assert hook, 'could not subscribe to window events'
    proc=subprocess.Popen([str(exe),'--config-dir='+str(ROOT/'portable_config'),
        '--focus-on='+setting,'--idle=yes','--pause=yes','--autocreate-playlist=no',
        '--window-minimized='+('yes' if minimized else 'no'),
        '--geometry=900x650+200+200',str(source)],cwd=ROOT,
        stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    try:
        deadline=time.monotonic()+12
        hwnd=None
        msg = wt.MSG()
        while time.monotonic()<deadline:
            while user32.PeekMessageW(c.byref(msg), None, 0, 0, 1):
                user32.TranslateMessage(c.byref(msg))
                user32.DispatchMessageW(c.byref(msg))
            hwnd=window(proc.pid)
            if (hwnd, show) in events and user32.IsWindowVisible(hwnd):
                break
            time.sleep(.002)
        assert (hwnd, show) in events, (setting, minimized, 'missing first show')
        want_focus = setting == 'open' and not minimized
        before = events[:events.index((hwnd, show))]
        assert ((hwnd, foreground) in before) == want_focus, (setting, minimized, events)
        assert (user32.GetForegroundWindow() == hwnd) == want_focus
        assert bool(user32.IsIconic(hwnd)) == minimized
        assert not user32.GetWindowLongW(hwnd, -20) & 8, 'unexpected WS_EX_TOPMOST'
        print('PASS', setting, 'minimized', minimized, 'foreground before show', want_focus, flush=True)
    finally:
        user32.UnhookWinEvent(hook)
        proc.terminate();proc.wait(timeout=5)
