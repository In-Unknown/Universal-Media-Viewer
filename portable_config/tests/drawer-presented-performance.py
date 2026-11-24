import time,json
import numpy as np
from player_session import ROOT,Player
from window_capture import window,capture_client
out=ROOT/'portable_config/cache/runtime/drawer-presented-performance'
with Player(out,geometry='1600x1000+20+20',extra_args=['--mute=yes','--pause=no','--playlist='+str(ROOT/'portable_config/cache/runtime/ui-scrolling/covers.m3u')]) as p:
 p.wait(lambda:(p.prop('user-data/viewer/audio-layout') or {}).get('queue')==18,20)
 hwnd=p.wait(lambda:window(p.proc.pid));time.sleep(.5);p.cmd('set_property','user-data/viewer/debug-info',True)
 result=[]
 for n in range(4):
  p.cmd('script-message-to','viewer_audio','toggle-playlist');start=time.monotonic();samples=[];last=None
  while time.monotonic()-start<.45:
   a=np.asarray(capture_client(hwnd));signature=a[:,a.shape[1]//2:,:3][::6,::6].tobytes();now=time.monotonic()
   if signature!=last:samples.append(now-start);last=signature
  result.append(dict(changed_captures=len(samples),intervals_ms=[round((b-a)*1000,2) for a,b in zip(samples,samples[1:])],render_ms=(p.prop('user-data/viewer/audio-layout') or {}).get('render_ms')))
 print(json.dumps(result));out.mkdir(parents=True,exist_ok=True);(out/'report.json').write_text(json.dumps(result))
