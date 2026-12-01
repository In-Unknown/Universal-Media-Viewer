"""Isolated real-player regression: controls, drawers and shared playback state."""
import json,os,subprocess,time,ctypes as c
from ctypes import wintypes as wt
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
OUT=ROOT/'portable_config/cache/player-controls';OUT.mkdir(parents=True,exist_ok=True)
def run(args):subprocess.run(args,check=True,timeout=25,stdout=subprocess.DEVNULL,stderr=subprocess.PIPE)
run(['ffmpeg','-v','error','-y','-f','lavfi','-i','sine=frequency=440:duration=36','-c:a','libmp3lame',str(OUT/'tone.mp3')])
run(['ffmpeg','-v','error','-y','-f','lavfi','-i','testsrc2=size=640x360:rate=30:duration=4','-f','lavfi','-i','sine=frequency=600:duration=4','-c:v','libx264','-preset','ultrafast','-c:a','aac',str(OUT/'video.mp4')])
pipe=r'\\.\pipe\mpv-controls-'+str(os.getpid())
startup=subprocess.STARTUPINFO();startup.dwFlags|=subprocess.STARTF_USESHOWWINDOW;startup.wShowWindow=0
proc=subprocess.Popen([str(ROOT/'build/runtime/mpv.exe'),'--config-dir='+str(ROOT/'portable_config'),'--idle=yes','--pause=yes','--autocreate-playlist=no','--focus-on=never',
    '--geometry=1100x800+6000+0','--script-opts=viewer_lifecycle-allow_idle=yes','--input-ipc-server='+pipe,'--log-file='+str(OUT/'player.log')],startupinfo=startup,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
connection=None;serial=0
def cmd(*args):
 global serial
 serial+=1;connection.write((json.dumps({'command':args,'request_id':serial})+'\n').encode())
 while True:
  line=bytearray()
  while not line.endswith(b'\n'):
   part=connection.read(1);assert part,'player closed IPC';line+=part
  r=json.loads(line)
  if r.get('request_id')==serial:
   if r['error']=='property not found':return None
   assert r['error']=='success',r
   return r.get('data')
def prop(name):return cmd('get_property',name)
def wait(fn,timeout=8):
 end=time.monotonic()+timeout
 while time.monotonic()<end:
  value=fn()
  if value:return value
  time.sleep(.08)
 raise AssertionError('condition timeout')
def region(name):return next(v for v in prop('user-data/viewer/audio-layout')['buttons'] if v['name']==name)
try:
 for _ in range(100):
  try:connection=open(pipe,'r+b',buffering=0);break
  except OSError:time.sleep(.05)
 assert connection
 cmd('loadfile',str(OUT/'tone.mp3'))
 wait(lambda: (prop('user-data/viewer/audio-layout') or {}).get('buttons'))
 time.sleep(.8) # initial audio window fit must settle before physical hit testing
 assert prop('user-data/viewer/window-style')['rounded']
 u,g=c.WinDLL('user32'),c.WinDLL('gdi32')
 u.GetWindowThreadProcessId.argtypes=[wt.HWND,c.POINTER(wt.DWORD)]
 u.GetClassNameW.argtypes=[wt.HWND,wt.LPWSTR,c.c_int]
 u.GetWindowRgn.argtypes=[wt.HWND,wt.HANDLE]
 g.CreateRectRgn.restype=wt.HANDLE;g.PtInRegion.argtypes=[wt.HANDLE,c.c_int,c.c_int];g.DeleteObject.argtypes=[wt.HANDLE]
 windows={}
 @c.WINFUNCTYPE(wt.BOOL,wt.HWND,wt.LPARAM)
 def enum(w,_):
  pid=wt.DWORD();u.GetWindowThreadProcessId(w,c.byref(pid))
  if pid.value==proc.pid:
   name=c.create_unicode_buffer(128);u.GetClassNameW(w,name,128);windows[name.value]=w
  return True
 u.EnumWindows(enum,0)
 if prop('user-data/viewer/window-style')['backend']=='native-fallback':
  assert 'mpv-viewer-soft-shadow' in windows
  r=g.CreateRectRgn(0,0,0,0);assert u.GetWindowRgn(windows['mpv'],r)>0
  assert not g.PtInRegion(r,0,0) and g.PtInRegion(r,50,50)
  g.DeleteObject(r)
 assert prop('user-data/viewer/playback-mode')=='shuffle'
 b=region('speed');cmd('mouse',int(b['x']+b['w']/2),int(b['y']+b['h']/2));time.sleep(.1)
 cmd('keypress','MBTN_LEFT');wait(lambda:prop('speed')==2)
 cmd('set_property','speed',4);cmd('keypress','MBTN_LEFT');wait(lambda:prop('speed')==5)
 cmd('keypress','MBTN_RIGHT');wait(lambda:prop('speed')==1)
 for mode in ['single','stop','list','shuffle']:
  cmd('script-message-to','viewer_playback','cycle');wait(lambda:prop('user-data/viewer/playback-mode')==mode)
  if mode=='stop':assert prop('keep-open')=='always'
 cmd('script-message-to','viewer_audio','toggle-info');time.sleep(.6)
 data=prop('user-data/viewer/audio-layout');assert data['drawer']=='info',data.keys()
 cmd('screenshot-to-file',str(OUT/'audio-info.png'),'window')
 cmd('keypress','ESC');time.sleep(.5);assert proc.poll() is None
 cmd('loadfile',str(OUT/'video.mp4'))
 wait(lambda:prop('user-data/viewer/mode')=='video')
 wait(lambda:(prop('user-data/viewer/decode-health') or {}).get('status')=='complete')
 assert prop('user-data/viewer/decode-health')['frames']==120
 cmd('script-message-to','viewer_ui','toggle-info')
 wait(lambda:(prop('user-data/viewer/video-spectrum-status') or {}).get('ready',0)>0)
 cmd('script-message-to','viewer_video_spectrum','wheel','5')
 wait(lambda:prop('user-data/viewer/video-spectrum-status')['duration']==28)
 cmd('screenshot-to-file',str(OUT/'video-info.png'),'window')
 cmd('keypress','ESC');wait(lambda:prop('user-data/viewer/info-visible')==False)
 priority=['play_pause','vol_ctrl','playlist_next','playlist_prev','fullscreen','info','speed']
 layouts={}
 u.SetWindowPos.argtypes=[wt.HWND,wt.HWND,c.c_int,c.c_int,c.c_int,c.c_int,wt.UINT]
 for width in [300,460,720,1080,1600]:
  u.SetWindowPos(windows['mpv'],None,0,0,width,700,0x0016)
  time.sleep(.25);cmd('script-message-to','modernz','osc-show');time.sleep(.15)
  controls=prop('user-data/viewer/control-bounds') or {}
  assert 'play_pause' in controls,(width,controls)
  admitted=[n for n in priority if n in controls]
  assert admitted==priority[:len(admitted)],(width,admitted)
  button_names=priority+['playlist','audio_track','sub_track','jump_backward','jump_forward','file_loop','screenshot','ontop']
  boxes=sorted([(b['x1'],b['x2'],n) for n,b in controls.items() if n in button_names])
  assert all(b[0]>=a[1]-.1 for a,b in zip(boxes,boxes[1:])),(width,boxes)
  layouts[width]=admitted
 (OUT/'responsive-layout.json').write_text(json.dumps(layouts,indent=2))
 cmd('screenshot-to-file',str(OUT/'video-controls.png'),'window')
 cmd('script-message-to','viewer_menu','toggle');wait(lambda:prop('user-data/viewer/context-menu-open'))
 time.sleep(.1);cmd('keypress','ESC');wait(lambda:prop('user-data/viewer/context-menu-open')==False)
 assert proc.poll() is None
 cmd('script-message-to','viewer_playback','adjacent','1')
 wait(lambda:(prop('user-data/viewer/toast') or {}).get('text')=='已是最后一个视频')
 cover=ROOT/'portable_config/cache/media-compatibility/cover.mp3'
 if cover.exists():
  cmd('loadfile',str(cover));wait(lambda:(prop('user-data/viewer/taskbar-thumbnail') or {}).get('source')=='cover')
  time.sleep(.8);cmd('screenshot-to-file',str(OUT/'audio-cover.png'),'window')
 assert 'Lua error' not in (OUT/'player.log').read_text(encoding='utf-8',errors='replace')
 print('PASS speed, modes, Esc, video spectrum, responsive controls, taskbar cover, end feedback')
finally:
 if connection:
  try:cmd('quit')
  except Exception:pass
  connection.close()
 try:proc.wait(timeout=4)
 except subprocess.TimeoutExpired:proc.terminate();proc.wait()
