"""Capture only synthetic menu probe strips; detect split backdrop/foreground frames."""
import argparse
import ctypes as c
from ctypes import wintypes as w
import json
import os
from pathlib import Path
import struct
import subprocess
import threading
import time
import numpy as np
from PIL import Image
from player_session import Player, ROOT
from window_capture import window, u, g

parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--video',action='store_true')
parser.add_argument('--legacy',action='store_true')
parser.add_argument('--iterations',type=int,default=12)
args=parser.parse_args()
os.environ['UMV_DEV_MODE']='1'
if args.legacy:
    os.environ['UMV_MENU_DLL']=str(ROOT/'build/runtime/portable_config/script-modules/viewer-menu-raster.dll')
else:
    state=json.loads((ROOT/'build/menu-development.json').read_text())
    os.environ['UMV_MENU_DLL']=str(ROOT/state['dll'])
label=('video' if args.video else 'image')+('-legacy' if args.legacy else '-popup')
out=ROOT/'portable_config/cache/menu-frame-sync'/label;out.mkdir(parents=True,exist_ok=True)
y,x=np.indices((900,1400));b=((x//5+y//5)%2)*145
media=out/'checker.png';Image.fromarray((b[:,:,None]+np.array([45,55,65])).astype('uint8')).save(media)
if args.video:
    video=out/'checker.mp4'
    subprocess.run([str(ROOT/'portable_config/windows/ffmpeg/bin/ffmpeg.exe'),'-v','error','-y','-loop','1','-i',str(media),'-vf','scroll=horizontal=0.02','-t',str(args.iterations*.55+3),'-r','30','-c:v','libx264','-preset','ultrafast',str(video)],check=True)
    media=video
u.GetDC.argtypes=[w.HWND];u.GetDC.restype=w.HDC
u.WindowFromPoint.argtypes=[w.POINT];u.WindowFromPoint.restype=w.HWND
u.GetSystemMetrics.argtypes=[c.c_int]
g.CreateDIBSection.argtypes=[w.HDC,c.c_void_p,c.c_uint,c.POINTER(c.c_void_p),w.HANDLE,w.DWORD];g.CreateDIBSection.restype=w.HBITMAP
g.BitBlt.argtypes=[w.HDC,c.c_int,c.c_int,c.c_int,c.c_int,w.HDC,c.c_int,c.c_int,w.DWORD]
with Player(out/'player',geometry='1200x800+60+60',extra_args=['--ontop=yes','--gpu-api=d3d11',str(media)]) as p:
    p.wait(lambda:p.prop('user-data/viewer/mode')==('video' if args.video else 'image'))
    if args.video:p.cmd('set_property','pause',False)
    hwnd=p.wait(lambda:window(p.proc.pid));time.sleep(.4)
    d=p.prop('osd-dimensions');scale=p.prop('display-hidpi-scale') or 1
    panel_w=min(276*scale,(d['w']-16*scale)/2)
    probes=[int(at+panel_w*.70) for at in (100,600)]
    x0,x1=probes[0],probes[1]+max(20,int(panel_w*.07));y0,height=220,100;width=x1-x0
    origin=w.POINT();u.ClientToScreen(hwnd,c.byref(origin))
    assert 0<x0<x1<d['w'] and y0+height<d['h']
    samples=[];errors=[];stop=threading.Event();events=[]
    def unobscured():
        # WindowFromPoint sends hit-test messages and can stall the measured UI.
        # Check top-level Z order/rectangles without calling the window procedure.
        visible=[False];safe=[True]
        @c.WINFUNCTYPE(w.BOOL,w.HWND,w.LPARAM)
        def visit(target,_):
            if target==hwnd:visible[0]=True;return False
            if u.IsWindowVisible(target):
                rect=w.RECT();u.GetWindowRect(target,c.byref(rect));pid=w.DWORD();u.GetWindowThreadProcessId(target,c.byref(pid))
                overlaps=rect.left<origin.x+x1 and rect.right>origin.x+x0 and rect.top<origin.y+y0+height and rect.bottom>origin.y+y0
                if overlaps and pid.value!=p.proc.pid:safe[0]=False;return False
            return True
        u.EnumWindows(visit,0)
        return visible[0] and safe[0]
    def capture():
        screen=u.GetDC(None);dc=g.CreateCompatibleDC(screen);ptr=c.c_void_p()
        header=c.create_string_buffer(struct.pack('<IiiHHIIiiII',40,width,-height,1,32,0,width*height*4,0,0,0,0)+bytes(1024))
        bitmap=g.CreateDIBSection(screen,header,0,c.byref(ptr),None,0);old=g.SelectObject(dc,bitmap)
        pixels=np.ctypeslib.as_array((c.c_ubyte*(width*height*4)).from_address(ptr.value)).reshape(height,width,4)
        try:
            while not stop.is_set():
                if not unobscured():raise AssertionError('Synthetic capture area obscured')
                start=time.perf_counter();g.BitBlt(dc,0,0,width,height,screen,origin.x+x0,origin.y+y0,0x40CC0020)
                row={'time':start,'captured':time.perf_counter(),'probes':[]}
                for left in probes:
                    block=pixels[:,left-x0:left-x0+20,:3].astype(float)
                    row['probes'].append({'mean':float(np.median(block.mean(axis=(1,2)))),'edge':float(np.median(np.abs(np.diff(block,axis=1)).mean(axis=(1,2))))})
                samples.append(row);time.sleep(.002)
        except Exception as error:errors.append(str(error))
        finally:g.SelectObject(dc,old);g.DeleteObject(bitmap);g.DeleteDC(dc);u.ReleaseDC(None,screen)
    thread=threading.Thread(target=capture);thread.start()
    try:
        time.sleep(.1)
        for index in range(args.iterations):
            position=index%2
            p.cmd('mouse',100 if position==0 else 600,100)
            start=time.perf_counter();p.cmd('script-message-to','viewer_menu','toggle')
            p.wait(lambda:p.prop('user-data/viewer/context-menu-open'))
            events.append({'kind':'open-or-relocate','time':start,'probe':position})
            time.sleep(.18)
            if index%3==2:
                start=time.perf_counter();p.cmd('script-message-to','viewer_menu','close');events.append({'kind':'close','time':start})
                time.sleep(.13)
        p.cmd('script-message-to','viewer_menu','close');time.sleep(.2)
    finally:stop.set();thread.join()
    assert not errors,errors
    assert len(samples)>50
    split=[]
    for row in samples:
        for probe in row['probes']:
            if (probe['mean']>90 and probe['edge']<15) or (probe['mean']<90 and probe['edge']>2):split.append(row);break
    latencies=[]
    for e in events:
        if e['kind']=='close':continue
        for f in samples:
            v=f['probes'][e['probe']]
            if f['time']>=e['time'] and v['mean']<90 and v['edge']<2:
                latencies.append(round((f['captured']-e['time'])*1000,2));break
    report={'backend':label,'samples':samples,'events':events,'split_frames':len(split),'complete_popup_upper_ms':latencies}
    (out/'report.json').write_text(json.dumps(report,indent=2),encoding='utf-8')
    print(json.dumps({'backend':label,'sampled_frames':len(samples),'split_frames':len(split),'median_complete_upper_ms':float(np.median(latencies)),'max_complete_upper_ms':max(latencies),'report':str(out/'report.json')}),flush=True)
    if not args.legacy:
        assert not split,'Backdrop and foreground were visibly separated'
        assert len(latencies)==args.iterations
        assert not float((p.prop('glsl-shader-opts') or {}).get('viewer-menu-glass/enabled',0))
