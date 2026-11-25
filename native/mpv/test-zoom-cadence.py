"""Compare actual synthetic zoom frames, never user media or UI callback counts."""
import ctypes as c,json,sys,time,statistics,os
from pathlib import Path
import numpy as np
from PIL import Image,ImageDraw
ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/'portable_config/tests'))
sys.path.append(str(ROOT/'portable_config/cache/runtime/capture-tools'))
from player_session import Player
from window_capture import window
from windows_capture import WindowsCapture
out=ROOT/'portable_config/cache/native-build/zoom-cadence';out.mkdir(parents=True,exist_ok=True)
a=Image.new('RGB',(1600,1000),(30,70,110));ImageDraw.Draw(a).ellipse((650,350,950,650),fill=(235,30,30));a.save(out/'source.png')
state=json.loads((ROOT/'.local-recovery/native-presentation/current.json').read_text())
stock=ROOT/state['backup']/'mpv.exe'
report=[]
for build in ('stock','native-off','native'):
 if len(sys.argv)>1 and sys.argv[1]!=build:continue
 exe=stock if build=='stock' else Path(os.environ.get('MPV_ZOOM_EXE',ROOT/'portable_config/cache/native-build/core-scene-build-runtime/mpv.exe'))
 flags=[] if build=='stock' else ['--viewer-scenes='+('yes' if build=='native' else 'no')]
 with Player(out/build,geometry='1600x1100+20+20',executable=exe,isolate_input=True,extra_args=[*flags,'--gpu-api=d3d11',str(out/'source.png')]) as p:
  p.wait(lambda:p.prop('user-data/viewer/mode')=='image')
  if build=='native':p.wait(lambda:p.cmd('viewer-scene-status')['window-shown'])
  hwnd=p.wait(lambda:window(p.proc.pid));time.sleep(.4)
  capture=WindowsCapture(window_hwnd=hwnd,cursor_capture=False);samples=[];commands=[]
  @capture.event
  def on_frame_arrived(frame,control):
   a=frame.frame_buffer[::4,::4,:3];mask=(a[:,:,2]>200)&(a[:,:,1]<80)&(a[:,:,0]<80)
   yy,xx=np.where(mask)
   if len(xx)>10:samples.append((time.perf_counter(),int(xx.max())-int(xx.min()),int(yy.max())-int(yy.min())))
  @capture.event
  def on_closed():pass
  control=capture.start_free_threaded()
  try:
   p.wait(lambda:samples);start=time.perf_counter()
   for i in range(48):
    when=start+i/24;time.sleep(max(0,when-time.perf_counter()));before=time.perf_counter()
    p.cmd('script-message-to','viewer_ui','zoom-center',str(.07 if (i//12)%2==0 else -.07))
    commands.append((time.perf_counter()-before)*1000)
   time.sleep(.35);end=time.perf_counter()
   status=p.cmd('viewer-scene-status') if build=='native' else None
   perf=p.prop('vo-passes')
  finally:control.stop();control.wait()
  changed=[];last=None
  for stamp,w,h in samples:
   if start<=stamp<=end and (w,h)!=last:changed.append(stamp);last=(w,h)
  gaps=[(b-a)*1000 for a,b in zip(changed,changed[1:])]
  row=dict(build=build,seconds=end-start,frames=len(samples),changed=len(changed),changes_per_second=len(changed)/(end-start),
    gap_median_ms=statistics.median(gaps) if gaps else None,gap_p95_ms=float(np.percentile(gaps,95)) if gaps else None,
    command_p95_ms=float(np.percentile(commands,95)),status=status,vo_passes=perf)
  report.append(row);print(json.dumps({k:v for k,v in row.items() if k not in ('vo_passes','status')}),flush=True)
(out/(sys.argv[1]+'-report.json' if len(sys.argv)>1 else 'report.json')).write_text(json.dumps(report,indent=2),encoding='utf8')
if len(report)==3:
 assert report[2]['changes_per_second']>=report[0]['changes_per_second']*.8,report
 assert report[2]['gap_p95_ms']<=report[0]['gap_p95_ms']+20,report
 assert report[2]['status']['accepted']<50,'Camera changes caused repeated UI scene reconstruction'
