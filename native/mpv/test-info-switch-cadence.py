"""Measure synthetic information-panel pixels after cached file switches."""
import hashlib,json,sys,time,statistics
from pathlib import Path
from PIL import Image
ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/'portable_config/tests'));sys.path.append(str(ROOT/'portable_config/cache/runtime/capture-tools'))
from player_session import Player
from window_capture import window
from windows_capture import WindowsCapture
out=ROOT/'portable_config/cache/native-build/info-switch-cadence';out.mkdir(parents=True,exist_ok=True)
for i in (0,1):Image.new('RGB',(1600+i*200,1000),(30,75+i*30,120)).save(out/('fixture-'+str(i)+'.png'))
state=json.loads((ROOT/'.local-recovery/native-presentation/current.json').read_text());stock=ROOT/state['backup']/'mpv.exe'
report=[]
for build,exe in [('stock',stock),('fixed',ROOT/'portable_config/cache/native-build/core-scene-build-runtime/mpv.exe')]:
 with Player(out/build,executable=exe,isolate_input=True,geometry='1600x1100+20+20',extra_args=['--gpu-api=d3d11',*(['--viewer-scenes=yes'] if build=='fixed' else []),str(out/'fixture-0.png')]) as p:
  p.wait(lambda:p.prop('user-data/viewer/mode')=='image');p.cmd('set_property','user-data/viewer/debug-info',True)
  p.cmd('script-message-to','viewer_ui','toggle-info');info=p.wait(lambda:p.prop('user-data/viewer/image-info'));time.sleep(.35)
  clip=info['clip'];x=round(clip['x']);y=round(clip['y']);w=round(clip['w']);samples=[]
  capture=WindowsCapture(window_hwnd=p.wait(lambda:window(p.proc.pid)),cursor_capture=False)
  @capture.event
  def on_frame_arrived(frame,control):
   pixels=frame.frame_buffer[y:y+110,x:x+w,:3].tobytes()
   samples.append((time.perf_counter(),hashlib.blake2s(pixels).hexdigest()))
  @capture.event
  def on_closed():pass
  control=capture.start_free_threaded();latencies=[]
  try:
   p.wait(lambda:samples)
   for i in (1,0,1,0,1,0):
    name='fixture-'+str(i)+'.png';before=samples[-1][1];start=time.perf_counter()
    p.cmd('loadfile',str(out/name))
    p.wait(lambda:name in json.dumps(p.prop('user-data/viewer/image-info') or {}))
    p.wait(lambda:any(t>start and h!=before for t,h in samples))
    latency=next(t-start for t,h in samples if t>start and h!=before);latencies.append(latency*1000)
    time.sleep(.08)
  finally:control.stop();control.wait()
  assert p.prop('user-data/viewer/info-visible'),'Information panel unexpectedly closed'
  row=dict(build=build,latencies_ms=latencies,median_ms=statistics.median(latencies),worst_ms=max(latencies));report.append(row);print(json.dumps(row),flush=True)
(out/'report.json').write_text(json.dumps(report,indent=2),encoding='utf8')
assert report[1]['median_ms']<report[0]['median_ms']+50,report
assert report[1]['worst_ms']<600,report
