"""Measure real render cadence and native resize hit tests in isolated players."""
import ctypes as c,time,json,sys,statistics,shutil,subprocess
from ctypes import wintypes as wt
from player_session import Player,ROOT
from window_capture import window,u
u.SendMessageW.argtypes=[wt.HWND,wt.UINT,wt.WPARAM,wt.LPARAM];u.SendMessageW.restype=wt.LPARAM
out=ROOT/'portable_config/cache/ui-responsiveness';out.mkdir(exist_ok=True)
report={}
with Player(out) as p:
    p.cmd('loadfile',str(ROOT/'portable_config/cache/media-compatibility/cover.mp3'))
    p.wait(lambda:(p.prop('user-data/viewer/audio-layout') or {}).get('cover'))
    p.cmd('set_property','user-data/viewer/debug-info',True)
    if '--many' in sys.argv:
        # Avoid one-second fixtures reaching EOF and changing tracks mid-animation.
        source=out/'long-cover.mp3'
        subprocess.run(['ffmpeg','-v','error','-y','-i',str(ROOT/'portable_config/cache/media-compatibility/cover.mp3'),'-af','apad','-t','30','-c:a','libmp3lame','-c:v','copy',str(source)],check=True,timeout=15)
        for n in range(12):
            media=out/f'track-{n}.mp3';shutil.copyfile(source,media)
        p.cmd('loadfile',str(out/'track-0.mp3'))
        p.wait(lambda:p.prop('path')==str(out/'track-0.mp3'))
        time.sleep(.3)
        for n in range(1,12):p.cmd('loadfile',str(out/f'track-{n}.mp3'),'append')
        p.wait(lambda:(p.prop('user-data/viewer/audio-layout') or {}).get('queue',0)>=12)
        time.sleep(1)
    time.sleep(.7)
    for mode in ['paused','playing']:
        p.cmd('set_property','pause',mode=='paused')
        samples=[];renders=[];stages={}
        for n in range(4):
            p.cmd('script-message-to','viewer_audio','toggle-playlist')
            deadline=time.monotonic()+.4;last=None;previous=None
            while time.monotonic()<deadline:
                data=p.prop('user-data/viewer/audio-layout')
                count=data['perf']['renders'];now=time.monotonic()
                if count!=last:
                    if 0<data['progress']<1:
                        samples.append(data['render_ms'])
                        for key,value in data['perf'].get('stages',{}).items():stages.setdefault(key,[]).append(value)
                        for key in ['playlist_art_ms','playlist_text_ms']:stages.setdefault(key,[]).append(data['perf'].get(key,0))
                        if previous:renders.append((now-previous)*1000)
                    previous=now;last=count
                time.sleep(.002)
        report[mode]={'render_median_ms':statistics.median(samples),'render_max_ms':max(samples),'interval_median_ms':statistics.median(renders),'interval_max_ms':max(renders),'frames':len(samples)}
        report[mode]['stage_medians_ms']={k:statistics.median(v) for k,v in stages.items()}
    w=window(p.proc.pid)
    p.cmd('set_property','pause',True)
    p.cmd('script-message-to','viewer_audio','toggle-playlist');time.sleep(.4)
    p.cmd('screenshot-to-file',str(out/'playlist-verified.png'),'window')
    p.cmd('script-message-to','viewer_audio','toggle-playlist');time.sleep(.3)
    for mode,media in [('image','portable_config/cache/media-compatibility/alpha.png'),('video','portable_config/cache/shell-covers/parent/nested/movie.mp4')]:
        p.cmd('loadfile',str(ROOT/media));p.wait(lambda:p.prop('user-data/viewer/mode')==mode);time.sleep(.3)
        r=wt.RECT();u.GetWindowRect(w,c.byref(r));hits={}
        for offset in [2,5,8,12,16,20]:
            x,y=r.right-offset,r.bottom-offset
            hits[offset]=u.SendMessageW(w,0x84,0,(x&65535)|((y&65535)<<16))
        report[mode+'_corner_hits']=hits
(out/(sys.argv[1] if len(sys.argv)>1 else 'report.json')).write_text(json.dumps(report,indent=2))
print(json.dumps(report,indent=2))
