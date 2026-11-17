"""Item 12: capture actual resize/zoom presentation, detect stray gray edge mats."""
import json,time,subprocess
import numpy as np
from PIL import Image
from player_session import Player,ROOT
from window_capture import window,capture,u
out=ROOT/'portable_config/cache/resize-edges';out.mkdir(parents=True,exist_ok=True)
image=out/'solid.png';Image.new('RGB',(640,480),(50,100,180)).save(image)
video=out/'solid.mp4'
subprocess.run(['ffmpeg','-v','error','-y','-f','lavfi','-i','color=c=0x3264b4:s=640x480:r=30:d=2','-c:v','libx264',str(video)],check=True,timeout=15)
report={}
with Player(out) as p:
    for mode,media in [('video',video),('image',image)]:
        p.cmd('loadfile',str(media));p.wait(lambda:p.prop('user-data/viewer/mode')==mode)
        p.cmd('set_property','window-minimized',False);w=p.wait(lambda:window(p.proc.pid));time.sleep(.4)
        frames=[];counts=[]
        for i in range(14):
            width=700+(i%5)*83;height=510+(i%4)*61
            u.SetWindowPos(w,None,6000,0,width,height,0x0010)
            if mode=='video':p.cmd('keypress','Ctrl+WHEEL_UP' if i%2==0 else 'Ctrl+WHEEL_DOWN')
            time.sleep(.025);im=capture(w)
            a=np.asarray(im).astype(int);h,ww=a.shape[:2];area=a[int(h*.25):int(h*.75),4:ww-4]
            gray=(np.max(area,axis=2)-np.min(area,axis=2)<=2)&(area[:,:,0]>=40)&(area[:,:,0]<=180)
            count=int(gray.sum());counts.append(count)
            assert count<10,(mode,i,count)
            if i in [0,6,13]:im.save(out/f'{mode}-{i}.png')
        report[mode]={'captured_resize_frames':14,'unexpected_gray_pixels':counts}
    assert 'Lua error' not in (out/'player.log').read_text(encoding='utf-8',errors='replace')
(out/'report.json').write_text(json.dumps(report,indent=2),encoding='utf-8')
print('PASS 28 presented resize frames; no stray gray mat in image/video content edges')
