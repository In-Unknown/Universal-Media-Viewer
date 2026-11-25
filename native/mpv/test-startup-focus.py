"""Launch a synthetic image like Explorer and check first-visible keyboard focus."""
import ctypes as c,subprocess,sys,time
from pathlib import Path
from PIL import Image
ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/'portable_config/tests'))
from window_capture import window
out=ROOT/'portable_config/cache/native-build/focus-test';out.mkdir(parents=True,exist_ok=True)
source=out/'synthetic.png';Image.new('RGB',(320,240),(45,65,85)).save(source)
exe=ROOT/'portable_config/cache/native-build/core-scene-build-runtime/mpv.exe'
user32=c.windll.user32
for setting in ('open','never'):
    proc=subprocess.Popen([str(exe),'--config-dir='+str(ROOT/'portable_config'),
        '--focus-on='+setting,'--idle=yes','--pause=yes','--autocreate-playlist=no',
        '--geometry=900x650+200+200',str(source)],cwd=ROOT,
        stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    try:
        deadline=time.monotonic()+12
        hwnd=None
        while time.monotonic()<deadline:
            hwnd=window(proc.pid)
            if hwnd and user32.IsWindowVisible(hwnd):break
            time.sleep(.03)
        assert hwnd and user32.IsWindowVisible(hwnd),(setting,'never became visible')
        time.sleep(.12)
        active=user32.GetForegroundWindow()
        assert (active==hwnd)==(setting=='open'),(setting,'foreground mismatch',active,hwnd)
        print('PASS',setting,'visible window foreground:',active==hwnd,flush=True)
    finally:
        proc.terminate();proc.wait(timeout=5)
