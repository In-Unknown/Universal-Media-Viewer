"""Capture only an isolated test player's WASAPI output and measure tone gaps."""
import argparse,json,subprocess,time,sys,ctypes as c,runpy
from pathlib import Path
import numpy as np
import psutil
from player_session import Player,ROOT

parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--output',type=Path,required=True)
parser.add_argument('--seconds',type=float,default=12)
parser.add_argument('--bare',action='store_true')
parser.add_argument('--stress',action='store_true')
parser.add_argument('--stall-core',action='store_true',help='Inject four 400 ms stalls in ONLY this test player main thread')
parser.add_argument('--format',choices=('wav','mp3','flac','ncm'),default='wav')
parser.add_argument('--spectrum',action='store_true')
parser.add_argument('--buffer',type=float,help='Test-only override after production on_preloaded policy')
parser.add_argument('--expect-gaps',action='store_true',help='Negative control must reproduce starvation')
args=parser.parse_args()
out=args.output.resolve();out.mkdir(parents=True,exist_ok=True)
media=out/'tone.wav'
ffmpeg=ROOT/'portable_config/windows/ffmpeg/bin/ffmpeg.exe'
subprocess.run([str(ffmpeg),'-v','error','-y','-f','lavfi','-i','sine=frequency=997:sample_rate=48000:duration=90',str(media)],check=True)
if args.format!='wav':
    encoded=out/('tone.mp3' if args.format=='ncm' else 'tone.'+args.format)
    subprocess.run([str(ffmpeg),'-v','error','-y','-i',str(media),str(encoded)],check=True)
    media=encoded
    if args.format=='ncm':
        pack=runpy.run_path(str(ROOT/'portable_config/tests/media-source.py'))['pack']
        media=out/'tone.ncm';pack(media,encoded.read_bytes(),{'musicName':'Continuity test tone'})
capture=ROOT/'portable_config/cache/runtime/audio-process-capture.exe'
capture_source=Path(__file__).with_name('audio-process-capture.cpp')
if not capture.exists() or capture.stat().st_mtime<capture_source.stat().st_mtime:
    subprocess.run(['C:/msys64/mingw64/bin/g++.exe','-std=c++17','-O2','-municode','-static',
                    '-Wall','-Wextra','-Wno-cast-function-type','-o',str(capture),str(capture_source),'-lole32','-luuid'],check=True)
extra=['--pause=no','--volume=5','--autocreate-playlist=no','--msg-level=all=warn,cplayer=debug,ao=debug']
if args.bare:extra+=['--load-scripts=no']
if args.buffer is not None:
    hook=out/'buffer-override.lua'
    hook.write_text("mp.add_hook('on_preloaded',80,function() mp.set_property_number('file-local-options/audio-buffer',"+str(args.buffer)+") end)",encoding='utf8')
    extra+=['--script='+str(hook)]
report={};workers=[];recorder=None
with Player(out/'player',geometry='1100x800+20+20',isolate_input=True,extra_args=extra) as p:
    process=psutil.Process(p.proc.pid)
    if args.stress:process.cpu_affinity(process.cpu_affinity()[-2:])
    p.cmd('loadfile',str(media))
    p.wait(lambda:p.prop('audio-pts') is not None)
    time.sleep(1)
    if args.spectrum:
        p.cmd('script-message-to','viewer_audio','toggle-info');time.sleep(.5)
    primary=None
    if args.stall_core:
        k=c.WinDLL('kernel32')
        k.OpenThread.argtypes=[c.c_uint,c.c_bool,c.c_uint];k.OpenThread.restype=c.c_void_p
        k.GetThreadTimes.argtypes=[c.c_void_p,*([c.POINTER(c.c_ulonglong)]*4)]
        k.CloseHandle.argtypes=[c.c_void_p];k.SuspendThread.argtypes=[c.c_void_p];k.ResumeThread.argtypes=[c.c_void_p]
        earliest=None
        for thread in process.threads():
            handle=k.OpenThread(0x0802,False,thread.id)
            if not handle:continue
            times=[c.c_ulonglong() for _ in range(4)]
            if k.GetThreadTimes(handle,*[c.byref(t) for t in times]) and (earliest is None or times[0].value<earliest):
                if primary:k.CloseHandle(primary)
                earliest=times[0].value;primary=handle
            else:k.CloseHandle(handle)
        assert primary,'Test main thread unavailable'
    try:
        if args.stress:
            for _ in range(2):
                worker=subprocess.Popen([sys.executable,'-c','while True: pass'],creationflags=subprocess.CREATE_NO_WINDOW)
                psutil.Process(worker.pid).cpu_affinity(process.cpu_affinity());workers.append(worker)
        recorder=subprocess.Popen([str(capture),str(p.proc.pid),str(args.seconds),str(out/'capture.f32')],stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True,creationflags=subprocess.CREATE_NO_WINDOW)
        ready=recorder.stdout.readline().strip()
        assert ready=='READY',(ready,recorder.stderr.read())
        cpu=process.cpu_times();samples=[];started=time.monotonic();stalls=0
        while time.monotonic()-started<args.seconds:
            if primary and stalls<4 and time.monotonic()-started>1+stalls*1.5:
                assert k.SuspendThread(primary)!=0xffffffff
                try:time.sleep(.4)
                finally:k.ResumeThread(primary)
                stalls+=1
            at=time.perf_counter();position=p.prop('audio-pts');latency=time.perf_counter()-at
            samples.append({'elapsed':time.monotonic()-started,'position':position,'ipc_ms':latency*1000})
            time.sleep(.05)
        stdout,stderr=recorder.communicate(timeout=5)
        assert recorder.returncode==0,(recorder.returncode,stdout,stderr)
        report['capture']=json.loads(stdout)
        after=process.cpu_times();report['cpu_seconds']=after.user+after.system-cpu.user-cpu.system
        report['ipc_max_ms']=max(s['ipc_ms'] for s in samples)
        report['audio_buffer']=p.prop('audio-buffer');report['samples']=samples
        report['injected_stalls']=stalls
        report['input']=p.prop('stream-open-filename')
    finally:
        if primary:k.CloseHandle(primary)
        if recorder and recorder.poll() is None:recorder.terminate();recorder.wait(timeout=3)
        for worker in workers:worker.terminate();worker.wait(timeout=3)
raw=np.fromfile(out/'capture.f32',dtype='<f4').reshape(-1,2)
# Exclude capture startup/teardown; a 997 Hz tone has nonzero energy in every
# 5 ms block. Compare amplitude to the run's median, independent of device gain.
raw=raw[48000:-48000];block=240
rms=np.sqrt(np.mean(raw[:len(raw)//block*block].reshape(-1,block,2)**2,axis=(1,2)))
threshold=float(np.median(rms))*.02
assert threshold>1e-10,'Loopback captured silence, not the test player'
gaps=[];start=None
for i,v in enumerate(np.append(rms,np.inf)):
    if v<threshold and start is None:start=i
    elif v>=threshold and start is not None:gaps.append((i-start)*5);start=None
report.update(gaps_ms=gaps,silence_ms=sum(gaps),peak=float(np.max(np.abs(raw))))
log=(out/'player/player.log').read_text(encoding='utf8',errors='replace')
report['background_readbacks']=log.count('Run command: screenshot-raw')
(out/'report.json').write_text(json.dumps(report,indent=2),encoding='utf8')
print(json.dumps({k:v for k,v in report.items() if k!='samples'}))
assert bool(gaps)==args.expect_gaps,('Unexpected audio continuity result',gaps)
assert report['capture']['discontinuities']==0,'Capture itself lost packets'
assert 'Lua error' not in log and 'stack traceback' not in log
