"""Adjacent comparison cache: original pixels, presented handoff and AV windows."""
import json,subprocess,time,urllib.request,psutil
from pathlib import Path
import numpy as np
from PIL import Image
from player_session import Player,ROOT
from window_capture import capture_client,window

out=ROOT/'portable_config/cache/runtime/neighbor-cache';out.mkdir(parents=True,exist_ok=True)
ffmpeg=ROOT/'portable_config/windows/ffmpeg/bin/ffmpeg.exe'
yy,xx=np.mgrid[:1536,:1024]
for i in range(4):
    a=np.stack([(xx*7+yy*3+i*71)%256,(xx+yy*11+i*31)%256,(xx*19+yy+i*43)%256],2).astype('uint8')
    Image.fromarray(a).save(out/f'{i}.tif')
    if i==0:Image.fromarray(a).save(out/'native.png')
playlist=out/'images.m3u';playlist.write_text('\n'.join(str(out/f'{i}.tif') for i in range(4)),encoding='utf8')
report={'image_switches':[]}
def state(p):return p.prop('user-data/viewer/image-stream-status') or {}
def settle(p,path):
    p.wait(lambda:(p.prop('user-data/viewer/metadata') or {}).get('path')==str(path),20)
    p.wait(lambda:state(p).get('phase')=='viewport',30)
    time.sleep(.15)
with Player(out/'images',geometry='1100x800+20+20',isolate_input=True,extra_args=[str(playlist)]) as p:
    settle(p,out/'0.tif');p.cmd('script-message-to','viewer_ui','actual-size');time.sleep(.4)
    info=p.prop('user-data/viewer/image-stream');prefix=info['shader_prefix']+'/'
    opts=p.prop('glsl-shader-opts');opts[prefix+'center_y']='-0.2';p.cmd('set_property','glsl-shader-opts',opts)
    # Use the real camera to record a non-fit pose, not just a shader override.
    p.cmd('script-message-to','viewer_ui','zoom-center','1');time.sleep(.4)
    hwnd=p.wait(lambda:window(p.proc.pid));a=np.asarray(capture_client(hwnd))[300:500,300:500,:3].astype(int)
    pose={k:v for k,v in p.prop('glsl-shader-opts').items() if k.startswith(prefix) and ('span_' in k or 'center_' in k)}
    p.cmd('playlist-next','force');settle(p,out/'1.tif')
    b=np.asarray(capture_client(hwnd))[300:500,300:500,:3].astype(int)
    for cycle in range(4):
        begin=time.perf_counter();p.cmd('playlist-prev','force')
        errors=[];seen=False
        while time.perf_counter()-begin<3:
            actual=np.asarray(capture_client(hwnd))[300:500,300:500,:3].astype(int)
            ea=int(np.abs(actual-a).max());eb=int(np.abs(actual-b).max())
            errors.append(min(ea,eb))
            if min(ea,eb)>1:
                Image.fromarray(actual.astype('uint8')).save(out/'transition-failure.png')
                Image.fromarray(a.astype('uint8')).save(out/'transition-expected-a.png')
                Image.fromarray(b.astype('uint8')).save(out/'transition-expected-b.png')
            if ea==0:seen=True;break
        assert seen,('cached image did not present original pixels',errors)
        first_exact_ms=(time.perf_counter()-begin)*1000
        assert max(errors)<=1,('intermediate blur/corrupt pixels',errors)
        assert p.prop('user-data/viewer/image-stream')['shader']==info['shader']
        for k,v in pose.items():assert p.prop('glsl-shader-opts')[k]==v,(k,v,p.prop('glsl-shader-opts')[k])
        p.wait(lambda:state(p).get('connections',0)>=cycle+2,15)
        assert state(p)['reused']
        report['image_switches'].append({'first_exact_ms':round(first_exact_ms,1),'worker_ready_ms':round((time.perf_counter()-begin)*1000,1),'frame_errors':errors})
        p.cmd('playlist-next','force');settle(p,out/'1.tif')
    # Leaving the neighbor range evicts source sessions; re-entering is safe.
    p.cmd('set_property','playlist-pos',3);settle(p,out/'3.tif');time.sleep(.8)
    p.cmd('set_property','playlist-pos',0);settle(p,out/'0.tif')
    assert p.prop('user-data/viewer/image-stream')['shader']!=info['shader']
    # Modifying a retained source invalidates its reader and remembered pose.
    prior=p.prop('user-data/viewer/image-stream')['shader']
    p.cmd('playlist-next','force');settle(p,out/'1.tif')
    Image.new('RGB',(1025,1536),(65,133,191)).save(out/'0.pending.tif')
    (out/'0.pending.tif').replace(out/'0.tif')
    p.cmd('playlist-prev','force');settle(p,out/'0.tif')
    assert p.prop('user-data/viewer/image-stream')['shader']!=prior
    assert p.prop('user-data/viewer/image-stream')['width']==1025
    log=(out/'images/player.log').read_text(encoding='utf8',errors='replace')
    assert 'Lua error' not in log and '大图加载失败' not in log
    workers=[c for c in psutil.Process(p.proc.pid).children() if c.name().startswith('viewer-image-worker')]
    assert len(workers)<=3
_,alive=psutil.wait_procs(workers,timeout=4)
assert not alive,'Pooled image workers survived player shutdown'

for name,args in [('video.mp4',['-f','lavfi','-i','testsrc2=s=320x240:r=10:d=12','-f','lavfi','-i','sine=d=12','-c:v','libx264','-c:a','aac']),
                  ('audio.mp3',['-f','lavfi','-i','sine=d=12','-c:a','libmp3lame'])]:
    subprocess.run([str(ffmpeg),'-v','error','-y',*args,str(out/name)],check=True)
av=out/'av.m3u';av.write_text('\n'.join(str(out/name) for name in ['video.mp4','audio.mp3','native.png']),encoding='utf8')
with Player(out/'av',extra_args=['--mute=yes',str(av)]) as p:
    p.wait(lambda:p.prop('video-params'))
    # Explicitly choose list mode across mixed audio/video transitions.
    for _ in range(4):p.cmd('script-message-to','viewer_playback','cycle')
    p.cmd('seek',5,'absolute+exact');time.sleep(.8)
    def ready(path):
        return any(e['path']==str(path) and e['ready'] for e in (p.prop('user-data/viewer/neighbor-cache') or {}).get('entries',[]))
    p.wait(lambda:ready(out/'audio.mp3'),15)
    p.cmd('playlist-next','force');p.wait(lambda:p.prop('user-data/viewer/mode')=='audio');p.cmd('seek',7,'absolute+exact');time.sleep(.8)
    p.wait(lambda:ready(out/'video.mp4'),15)
    base=p.prop('user-data/viewer/media-source-service')['base']
    http=urllib.request.build_opener(urllib.request.ProxyHandler({}))
    stats_url=base+str(out/'video.mp4').encode().hex()+'/cache-stats'
    before=json.loads(http.open(stats_url,timeout=3).read())
    p.cmd('playlist-prev','force');p.wait(lambda:p.prop('user-data/viewer/mode')=='video' and p.prop('time-pos') is not None)
    assert abs(p.prop('time-pos')-5)<.2,p.prop('time-pos')
    assert p.prop('stream-open-filename').startswith('http://127.0.0.1:'),p.prop('stream-open-filename')
    after=json.loads(http.open(stats_url,timeout=3).read())
    assert after['hits']>before['hits'],(before,after)
    assert after['total_bytes']<=144*1024**2
    report['byte_cache']={'before':before,'after':after}
    p.wait(lambda:ready(out/'audio.mp3'),15)
    p.cmd('playlist-next','force');p.wait(lambda:p.prop('user-data/viewer/mode')=='audio' and p.prop('time-pos') is not None)
    assert abs(p.prop('time-pos')-7)<.2,p.prop('time-pos')
    report['av']=p.prop('user-data/viewer/neighbor-cache')
    assert len(report['av']['entries'])<=3
    # Native PNG also retains original bytes and its full-resolution camera.
    p.wait(lambda:ready(out/'native.png'),15)
    p.cmd('playlist-next','force');p.wait(lambda:p.prop('user-data/viewer/mode')=='image')
    assert p.prop('stream-open-filename').startswith('http://127.0.0.1:')
    p.cmd('script-message-to','viewer_ui','actual-size');time.sleep(.2)
    pose={k:v for k,v in p.prop('glsl-shader-opts').items() if k.startswith('viewer-image-transform/')}
    p.cmd('screenshot-to-file',str(out/'native-before.png'),'window')
    p.cmd('playlist-prev','force');p.wait(lambda:p.prop('user-data/viewer/mode')=='audio');time.sleep(.7)
    p.cmd('playlist-next','force');p.wait(lambda:p.prop('user-data/viewer/mode')=='image');time.sleep(.2)
    for k,v in pose.items():assert p.prop('glsl-shader-opts')[k]==v,(k,v,p.prop('glsl-shader-opts')[k])
    p.cmd('screenshot-to-file',str(out/'native-after.png'),'window')
    a=np.asarray(Image.open(out/'native-before.png'))[300:500,300:500]
    b=np.asarray(Image.open(out/'native-after.png'))[300:500,300:500]
    assert np.array_equal(a,b),'Native PNG revisit pixels changed'
    assert 'Lua error' not in (out/'av/player.log').read_text(encoding='utf8',errors='replace')
(out/'report.json').write_text(json.dumps(report,indent=2,ensure_ascii=False),encoding='utf8')
print(json.dumps(report,ensure_ascii=False))
