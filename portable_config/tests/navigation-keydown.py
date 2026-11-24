import time,json
from pathlib import Path
from PIL import Image
import numpy as np
from player_session import ROOT,Player
from window_capture import window,capture_client
out=ROOT/'portable_config/cache/runtime/navigation-performance';out.mkdir(parents=True,exist_ok=True)
files=[]
for i in range(256):
 f=out/f'{i:03}.png';Image.new('RGB',(960,640),((i*73)%240+8,(i*113)%240+8,(i*151)%240+8)).save(f);files.append(f)
reports=[]
for native in [False]:
 with Player(out/('native' if native else 'full'),geometry='960x720+20+20',isolate_input=True,extra_args=(['--load-scripts=no','--no-config'] if native else [])+['--keep-open=yes','--msg-level=all=warn',str(files[0])]) as p:
  p.wait(lambda:p.prop('video-params/w')==960,20);hwnd=p.wait(lambda:window(p.proc.pid));time.sleep(.3)
  for f in files[1:]:p.cmd('loadfile',str(f),'append')
  colors=[];times=[];p.cmd('set_property','input-ar-rate',120);p.cmd('set_property','input-ar-delay',0);p.cmd('keydown','RIGHT');start=time.monotonic()
  for i in range(120):
   frame=np.asarray(capture_client(hwnd));colors.append(tuple(int(x) for x in frame[frame.shape[0]//2,frame.shape[1]//2,:3]));times.append(time.monotonic()-start)
   time.sleep(max(0,(i+1)/120-(time.monotonic()-start)))
  p.cmd('keyup','RIGHT');time.sleep(.5)
  assert p.prop('playlist-pos')>10
  assert len(set(colors))>=5, 'display starvation'
  reports.append(dict(native=native,inputs=120,seconds=times[-1],visible_colors=len(set(colors)),transitions=sum(a!=b for a,b in zip(colors,colors[1:])),final_width=p.prop('video-params/w'),idle=p.prop('idle-active')))
print(json.dumps(reports));(out/'report.json').write_text(json.dumps(reports,indent=2))
