"""Capture only synthetic player HWNDs through Windows Graphics Capture."""
import json, sys, time
from pathlib import Path
from threading import Lock
import numpy as np
import cv2
from PIL import Image

cv2.setNumThreads(1)

def circle_ratio(red):
    # Other UI elements may be red too (for example the volume popup). The
    # fixture is the largest connected red shape, not their combined bounds.
    count, _, stats, _ = cv2.connectedComponentsWithStats(red.astype(np.uint8), 8)
    if count <= 1:
        return None
    shape = stats[1 + np.argmax(stats[1:, cv2.CC_STAT_AREA])]
    if shape[cv2.CC_STAT_AREA] <= 100:
        return None
    return float(shape[cv2.CC_STAT_WIDTH]) / float(shape[cv2.CC_STAT_HEIGHT])

# A disconnected red slider must not hide a genuinely distorted fixture.
probe = np.zeros((100, 180), dtype=np.uint8)
cv2.circle(probe, (40, 40), 30, 1, -1)
probe[85:90, 110:175] = 1
assert circle_ratio(probe) == 1
assert abs(circle_ratio(cv2.resize(probe, (360, 100), interpolation=cv2.INTER_NEAREST)) - 1) > .045

ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/'portable_config/tests'))
sys.path.append(str(ROOT/'portable_config/cache/runtime/capture-tools'))
from player_session import Player
from window_capture import window
from windows_capture import WindowsCapture

out=ROOT/'portable_config/cache/native-build/compositor-test'
media=ROOT/'portable_config/cache/native-build/viewer-scene-test/media'
exe=ROOT/'portable_config/cache/native-build/core-scene-build-runtime/mpv.exe'
report=[]
for mode,ext in [('image','png'),('video','mp4'),('audio','flac')]:
    if len(sys.argv)>1 and sys.argv[1]!=mode:continue
    with Player(out/mode,geometry='1100x800+20+20',executable=exe,isolate_input=True,extra_args=[
        '--viewer-scenes=yes','--gpu-api=d3d11',str(media/('source.'+ext))]) as p:
        hwnd=p.wait(lambda:window(p.proc.pid))
        p.wait(lambda:p.cmd('viewer-scene-status')['window-shown'])
        capture=WindowsCapture(window_hwnd=hwnd,cursor_capture=False)
        lock=Lock();samples=[];failures=[];event='initial'
        @capture.event
        def on_frame_arrived(frame,control):
            a=frame.frame_buffer[::3,::3,:3]
            white=float(np.all(a>180,axis=2).mean())
            ratio=None
            if mode in ('image','audio'):
                red=(a[:,:,2]>210)&(a[:,:,1]<110)&(a[:,:,0]<110)
                ratio=circle_ratio(red)
            bad=white>.15 or (ratio is not None and abs(ratio-1)>.045)
            row=dict(event=event,width=frame.width,height=frame.height,white=white,circle_ratio=ratio)
            with lock:
                samples.append(row)
                if bad:
                    if not failures:
                        Image.fromarray(frame.frame_buffer[:,:,:3][:,:,::-1].copy()).save(out/mode/'failure.png')
                    failures.append(row)
        @capture.event
        def on_closed():pass
        control=capture.start_free_threaded()
        try:
            p.wait(lambda:len(samples)>0)
            for _ in range(2):
                for prop,value in [('window-maximized',True),('window-maximized',False),
                    ('fullscreen',True),('fullscreen',False),
                    ('window-minimized',True),('window-minimized',False)]:
                    event=prop+':'+str(value);p.cmd('set_property',prop,value);time.sleep(.18)
            time.sleep(.2)
        finally:control.stop();control.wait()
        row=dict(mode=mode,samples=samples,failures=failures)
        report.append(row)
        (out/'report.json').write_text(json.dumps(report,indent=2),encoding='utf8')
        assert not failures,(mode,failures[:3])
        print('PASS',mode,len(samples),'compositor frames',flush=True)
