"""Test the complete player's fallback/content taskbar states over file changes."""
import json,os,subprocess,time
import shutil
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
fixture=ROOT/'portable_config/cache/media-compatibility'
pipe=r'\\.\pipe\mpv-icons-'+str(os.getpid())
startup=subprocess.STARTUPINFO();startup.dwFlags|=subprocess.STARTF_USESHOWWINDOW;startup.wShowWindow=0
proc=subprocess.Popen([str(ROOT/'build/runtime/mpv.exe'),'--config-dir='+str(ROOT/'portable_config'),
    '--idle=yes','--keep-open=yes','--pause=yes','--script-opts=viewer_lifecycle-allow_idle=yes',
    '--autocreate-playlist=no','--geometry=900x700+6000+0','--focus-on=never',
    '--input-ipc-server='+pipe,'--log-file='+str(fixture/'taskbar-test.log')],startupinfo=startup)
connection=None;serial=0
def command(*args):
    global serial
    serial+=1;connection.write((json.dumps({'command':args,'request_id':serial})+'\n').encode())
    while True:
        line=bytearray()
        while not line.endswith(b'\n'):
            part=connection.read(1);assert part,'IPC closed';line+=part
        reply=json.loads(line)
        if reply.get('request_id')==serial:
            if reply['error']=='property not found':return None
            assert reply['error']=='success',reply
            return reply.get('data')
try:
    for _ in range(100):
        try:connection=open(pipe,'r+b',buffering=0);break
        except OSError:time.sleep(.05)
    assert connection
    subprocess.run([shutil.which('ffmpeg'),'-v','error','-nostdin','-y','-f','lavfi','-i','color=black:size=320x200:duration=2','-c:v','libx264','-preset','ultrafast',str(fixture/'black-taskbar.mp4')],check=True,timeout=15)
    for name,kind,source in [('progressive.jfif','image','content'),('legacy-mpeg4.avi','video','content'),('audio.mp3','audio','fallback'),('vector.svg','image','content'),('black-taskbar.mp4','video','cover')]:
        command('loadfile',str(fixture/name),'replace');deadline=time.monotonic()+8;state={}
        while time.monotonic()<deadline:
            state=command('get_property','user-data/viewer/taskbar-thumbnail') or {}
            if state.get('kind')==kind and state.get('source')==source and str(state.get('path','')).endswith(name):break
            time.sleep(.1)
        assert state.get('kind')==kind and state.get('source')==source and str(state.get('path','')).endswith(name),(name,state)
        assert state.get('small')!='0ULL' and state.get('large')!='0ULL',state
        if source=='cover':assert command('get_property','time-pos')<.1, 'Cover extraction must not seek the playing video'
        print(name,state,flush=True)
    print('PASS real window taskbar icons and file changes',flush=True)
finally:
    if connection:
        try:command('quit')
        except Exception:pass
        connection.close()
    try:proc.wait(timeout=4)
    except subprocess.TimeoutExpired:proc.terminate();proc.wait()
