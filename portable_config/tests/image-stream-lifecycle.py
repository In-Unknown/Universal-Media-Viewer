"""Fresh-process startup sizes, non-gray pixels, early cancel and closing tail.

Uses only owned test processes. Capture reads the presented client, never asks
mpv to redraw. Polling cannot certify every DWM scanout frame.
"""
import argparse,ctypes as c,json,threading,time
from ctypes import wintypes as wt
from pathlib import Path
import numpy as np
from player_session import Player
from window_capture import capture_client,window,u

parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--source',type=Path,required=True)
parser.add_argument('--output',type=Path,required=True)
parser.add_argument('--repeat',type=int,default=10)
args=parser.parse_args();out=args.output.resolve();out.mkdir(parents=True,exist_ok=True)
u.PostMessageW.argtypes=[wt.HWND,wt.UINT,wt.WPARAM,wt.LPARAM]
results=[]
for repeat in range(args.repeat):
    started=time.perf_counter();samples=[];stop=threading.Event()
    player=Player(out/str(repeat),isolate_input=True,extra_args=[str(args.source)])
    def watch():
        while not stop.is_set():
            hwnd=window(player.proc.pid)
            if hwnd and u.IsWindowVisible(hwnd):
                r=wt.RECT();u.GetClientRect(hwnd,c.byref(r))
                size=(r.right,r.bottom)
                if not samples or samples[-1]['size']!=size:
                    samples.append(dict(ms=(time.perf_counter()-started)*1000,size=size))
            stop.wait(.005)
    watcher=threading.Thread(target=watch);watcher.start()
    try:
        with player as p:
            def ready():
                state=p.prop('user-data/viewer/image-stream-status') or {}
                assert state.get('phase')!='error',state
                return state.get('phase')=='viewport'
            p.wait(ready,60)
            hwnd=window(p.proc.pid);first_pixels=None
            while time.perf_counter()-started<65:
                frame=np.asarray(capture_client(hwnd));d=p.prop('osd-dimensions')
                top=round(d['h']*p.prop('video-margin-ratio-top'))
                bottom=round(d['h']*p.prop('video-margin-ratio-bottom'))
                patch=frame[top+16:d['h']-bottom-16,16:d['w']-16,:3]
                if np.std(patch.astype(float))>5:
                    first_pixels=(time.perf_counter()-started)*1000;break
                time.sleep(.01)
            assert first_pixels is not None,'Only gray pixels after worker completed'
            time.sleep(.15)
            assert len(samples)==1,('Intermediate visible startup sizes',samples)
            state=p.prop('user-data/viewer/image-stream-status')
            # Cancel through the same WM_CLOSE route as the title-bar button.
            # Skip chrome/toasts; require the visible last image to remain intact.
            time.sleep(1.2)
            baseline=np.asarray(capture_client(hwnd))
            y0,y1=top+32,d['h']-bottom-32;x0,x1=32,d['w']-32
            baseline=baseline[y0:y1,x0:x1].astype(int)
            u.PostMessageW(hwnd,0x10,0,0);tail=[];deadline=time.perf_counter()+4
            while p.proc.poll() is None and time.perf_counter()<deadline:
                if not u.IsWindow(hwnd) or not u.IsWindowVisible(hwnd):break
                try:shot=capture_client(hwnd)
                except (AssertionError,OSError):break
                # The window/surface can disappear during synchronous readback.
                if not u.IsWindow(hwnd) or not u.IsWindowVisible(hwnd) or p.proc.poll() is not None:break
                actual=np.asarray(shot)[y0:y1,x0:x1].astype(int)
                if actual.shape!=baseline.shape:continue
                error=np.abs(actual-baseline);changed=float(np.mean(np.max(error,axis=2)>3))
                tail.append(changed)
                if changed>.02:
                    shot.save(out/f'close-{repeat}-failure.png')
                    raise AssertionError(('Closing exposed a different image',repeat,changed))
            row=dict(repeat=repeat,window_samples=samples,pixels_ms=first_pixels,
                     decode_ms=state.get('decode_ms'),closing_captures=len(tail),closing_changed=max(tail,default=0))
            results.append(row);print(json.dumps(row),flush=True)
    finally:
        stop.set();watcher.join();player.close()
(out/'report.json').write_text(json.dumps(results,indent=2),encoding='utf-8')
