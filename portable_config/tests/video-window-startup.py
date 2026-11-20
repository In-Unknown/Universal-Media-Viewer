"""Sample real visible HWND sizes from process creation, including before IPC.

Checks small, portrait, non-square-pixel and rotation-tagged videos. Polling at
1 ms can detect the former ~80 ms intermediate, not certify every DWM scanout.
"""
import argparse,ctypes as c,json,subprocess,threading,time
from ctypes import wintypes as wt
from pathlib import Path
from player_session import Player,ROOT
from window_capture import window,u,capture_client

parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--output',type=Path,required=True)
parser.add_argument('--repeat',type=int,default=3)
parser.add_argument('--only',choices=['small','portrait','anamorphic','rotated'])
args=parser.parse_args();out=args.output.resolve();out.mkdir(parents=True,exist_ok=True)
ffmpeg=ROOT/'portable_config/windows/ffmpeg/bin/ffmpeg.exe'
sources=[]
for name,size,sar in [('small','320x180','1'),('portrait','180x320','1'),('anamorphic','320x180','2')]:
    path=out/(name+'.mp4')
    subprocess.run([str(ffmpeg),'-v','error','-nostdin','-y','-f','lavfi','-i',
        f'testsrc2=s={size}:r=5:d=2','-vf','setsar='+sar,'-c:v','libx264',
        '-threads','2','-preset','ultrafast',str(path)],check=True,timeout=20)
    sources.append((name,path))
rotated=out/'rotated.mp4'
subprocess.run([str(ffmpeg),'-v','error','-nostdin','-y','-display_rotation','90','-i',str(sources[0][1]),
    '-c','copy',str(rotated)],check=True,timeout=10)
probe=json.loads(subprocess.check_output([str(ffmpeg.with_name('ffprobe.exe')),'-v','error',
    '-show_entries','stream_side_data=rotation','-of','json',str(rotated)]))
assert any(abs(d.get('rotation',0))==90 for s in probe['streams'] for d in s.get('side_data_list',[])),probe
sources.append(('rotated',rotated));results=[]
for name,source in sources:
    if args.only and name!=args.only:continue
    for repeat in range(args.repeat):
        begin=time.perf_counter();samples=[];stop=threading.Event();checks=[0]
        player=Player(out/f'{name}-{repeat}',geometry='',isolate_input=True,extra_args=[str(source)])
        def watch():
            while not stop.is_set():
                hwnd=window(player.proc.pid)
                if hwnd and u.IsWindowVisible(hwnd):
                    r=wt.RECT();u.GetClientRect(hwnd,c.byref(r));state=[hwnd,r.right,r.bottom];checks[0]+=1
                    if not samples or samples[-1]['state']!=state:
                        samples.append(dict(ms=(time.perf_counter()-begin)*1000,state=state))
                stop.wait(.001)
        observer=threading.Thread(target=watch);observer.start()
        try:
            with player as p:
                p.wait(lambda:p.prop('video-out-params'),10);time.sleep(.7)
                params=p.prop('video-out-params');hwnd=window(p.proc.pid)
                capture_client(hwnd).save(out/f'{name}-{repeat}.png')
                assert len(samples)==1,(name,'Intermediate visible size',samples)
                width,height=samples[0]['state'][1:]
                expected=params['dw']/params['dh']
                rotation=params.get('rotate',0)%180
                if rotation==90:expected=1/expected
                assert abs(width/height/expected-1)<.005,(name,width,height,params)
                assert max(width,height)>1000,(name,'Still source-sized',samples)
                if name=='small' and repeat==0:
                    p.cmd('loadfile',str(rotated),'replace');time.sleep(.5)
                    assert len(samples)==1,('Switch resized/replaced window',samples)
                results.append(dict(name=name,repeat=repeat,samples=samples,visible_polls=checks[0],params=params))
        finally:
            stop.set();observer.join();player.close()
        print(name,repeat,samples,flush=True)
# Explicit startup geometry must also avoid a later automatic fit.
with Player(out/'explicit',geometry='900x600',isolate_input=True,extra_args=[str(sources[0][1])]) as p:
    p.wait(lambda:p.prop('video-out-params'));time.sleep(.3)
    r=wt.RECT();u.GetClientRect(window(p.proc.pid),c.byref(r));assert (r.right,r.bottom)==(900,600),(r.right,r.bottom)
(out/'report.json').write_text(json.dumps({'runs':results,'explicit_geometry_preserved':True},indent=2),encoding='utf-8')
print('PASS first-visible size, aspect, switching and explicit geometry',flush=True)
