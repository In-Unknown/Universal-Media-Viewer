"""Sample intermediate presented resize frames using square source fiducials."""
import argparse,ctypes as c,json,time
from pathlib import Path
import numpy as np
from PIL import Image
from player_session import Player
from window_capture import window,capture_client,u
parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--output',type=Path,required=True)
parser.add_argument('--player-option',action='append',default=[])
parser.add_argument('--disable-transitions',action='store_true')
args=parser.parse_args();out=args.output.resolve();out.mkdir(parents=True,exist_ok=True)
pixels=np.zeros((17001,790,3),np.uint8);pixels[:]=(30,60,90)
for y in range(128,16900,256):pixels[y:y+64,128:192]=255
path=out/'squares.tif';Image.fromarray(pixels).save(path)
report=[]
with Player(out/'player',isolate_input=True,extra_args=args.player_option+[str(path)]) as p:
    p.wait(lambda:(p.prop('user-data/viewer/image-stream-status') or {}).get('phase')=='viewport',30)
    hwnd=window(p.proc.pid);time.sleep(.3)
    if args.disable_transitions:
        dwm=c.WinDLL('dwmapi');value=c.c_int(1)
        dwm.DwmSetWindowAttribute(c.c_void_p(hwnd),3,c.byref(value),4)
    for i in range(24):
        ww,hh=[(550,900),(1100,550),(800,950),(400,700)][i%4]
        if i==8:p.cmd('set_property','window-maximized',True)
        elif i==9:p.cmd('set_property','window-maximized',False)
        elif i==16:p.cmd('set_property','fullscreen',True)
        elif i==17:p.cmd('set_property','fullscreen',False)
        else:u.SetWindowPos(hwnd,None,20,20,ww,hh,0x0014)
        for j in range(4):
            image=capture_client(hwnd);frame=np.asarray(image)
            # Exclude chrome and possible loading notices. Source fiducials are
            # pure white; image background is colored, canvas/chrome dark.
            white=np.all(frame>250,axis=2);white[:220]=False;white[-160:]=False
            rows=np.any(white,axis=1);edges=np.diff(np.r_[False,rows,False].astype(int))
            sizes=[]
            for lo,hi in zip(np.flatnonzero(edges==1),np.flatnonzero(edges==-1)):
                if lo<=220 or hi>=frame.shape[0]-160:continue
                yy,xx=np.nonzero(white[lo:hi]);width=xx.max()-xx.min()+1;height=hi-lo
                if min(width,height)<8:continue
                sizes.append([int(width),int(height)])
                if abs(width-height)>2:
                    image.save(out/f'failure-{i}-{j}.png')
                    raise AssertionError(('Stretched source square',i,j,width,height))
            report.append(dict(transition=i,sample=j,size=image.size,squares=sizes))
            time.sleep(.01)
assert sum(bool(r['squares']) for r in report)>50
(out/'report.json').write_text(json.dumps(report,indent=2))
print('Intermediate frames:',len(report),'square-bearing frames:',sum(bool(r['squares']) for r in report),flush=True)
