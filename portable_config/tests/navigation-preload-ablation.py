import time,json
from pathlib import Path
from PIL import Image
import numpy as np
from player_session import ROOT,Player
from window_capture import window,capture_client
out=ROOT/'portable_config/cache/runtime/navigation-performance';out.mkdir(parents=True,exist_ok=True)
files=[]
for i in range(64):
 f=out/f'{i:03}.png';Image.new('RGB',(960,640),((i*73)%240+8,(i*113)%240+8,(i*151)%240+8)).save(f);files.append(f)
reports=[]
original=ROOT/'portable_config/scripts/viewer-ui.lua'
variant=out/'viewer-ui.lua'
code=original.read_text();code=code.replace("mp.add_hook('on_preloaded',60,function()", "mp.add_hook('on_preloaded',60,function() if true then return end")
variant.write_text(code)

for native in ['no-preload']:
 with Player(out/native,geometry='960x720+20+20',isolate_input=True,extra_args=(['--load-scripts=no']+['--script='+str(f) for f in (ROOT/'portable_config/scripts').iterdir() if f.suffix in ['.lua','.js'] and f.stem!='viewer-ui' and not (native=='no-ui' and f.stem in ['viewer-ui','viewer-audio','modernz','viewer-menu','viewer-feedback']) and not (native=='no-background' and f.stem in ['taskbar-thumbnail','viewer-neighbor-cache','viewer-decode-health','viewer-folder-preview','viewer-video-spectrum']) and not (native=='no-hooks' and f.stem in ['viewer-playlist','viewer-image-stream','viewer-media-source','viewer-neighbor-cache','viewer-audio','viewer-dependencies'])] +['--script='+str(variant)] if native!='full' else [])+['--keep-open=yes',str(files[0])]) as p:
  p.wait(lambda:p.prop('video-params/w')==960,20);hwnd=p.wait(lambda:window(p.proc.pid));time.sleep(.3)
  for f in files[1:]:p.cmd('loadfile',str(f),'append')
  colors=[];times=[];start=time.monotonic()
  for i in range(45):
   p.cmd('playlist-next','force');frame=np.asarray(capture_client(hwnd));colors.append(tuple(int(x) for x in frame[frame.shape[0]//2,frame.shape[1]//2,:3]));times.append(time.monotonic()-start)
   time.sleep(max(0,(i+1)/30-(time.monotonic()-start)))
  time.sleep(.5)
  reports.append(dict(native=native,inputs=45,seconds=times[-1],visible_colors=len(set(colors)),transitions=sum(a!=b for a,b in zip(colors,colors[1:])),final_width=p.prop('video-params/w'),idle=p.prop('idle-active')))
print(json.dumps(reports));(out/'report.json').write_text(json.dumps(reports,indent=2))
