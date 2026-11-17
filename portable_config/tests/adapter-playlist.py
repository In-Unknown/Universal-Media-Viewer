"""Real auto-playlist, mixed-format navigation and adapter category regression."""
import json,runpy,subprocess,sys
from pathlib import Path
from player_session import Player,ROOT
sys.stdout.reconfigure(encoding='utf-8')
OUT=ROOT/'task-records/2026-11-18-adapter-playlist'
FIX=OUT/'fixtures'
def fixtures():
    FIX.mkdir(parents=True,exist_ok=True)
    subprocess.run(['ffmpeg','-v','error','-y','-f','lavfi','-i','sine=duration=2','-c:a','libmp3lame',str(FIX/'02 ordinary.mp3')],check=True)
    helpers=runpy.run_path(str(ROOT/'portable_config/tests/media-source.py'))
    for name in ('01 wrapped.ncm','03 wrapped.ncm'):
        helpers['pack'](FIX/name,(FIX/'02 ordinary.mp3').read_bytes(),{'musicName':name,'artist':[['Fixture',0]],'album':'Adapters'})
def main():
    import time
    fixtures();report=[]
    expected=['01 wrapped.ncm','02 ordinary.mp3','03 wrapped.ncm']
    def names(p):return [Path(x['filename']).name for x in p.prop('playlist')]
    def ready(p,name):
        p.wait(lambda:Path(p.prop('path') or '').name==name and p.prop('audio-params'),10)
        p.wait(lambda:(p.prop('user-data/viewer/audio-layout') or {}).get('path')==str(FIX/name),10)
    def ordered(p):
        # Default is shuffle; exercise it before returning to natural order.
        for _ in range(4):
            if p.prop('user-data/viewer/playback-mode')=='list':break
            p.cmd('script-message-to','viewer_playback','cycle');time.sleep(.08)
        p.wait(lambda:names(p)==expected)
    for name in expected:
        # Command-line file models Explorer launch, including script startup.
        with Player(OUT/name,extra_args=['--autocreate-playlist=same','--mute=yes',str(FIX/name)]) as p:
            p.cmd('set_property','user-data/viewer/debug-info',True)
            ready(p,name);p.wait(lambda:len(names(p))==3)
            assert sorted(names(p))==expected
            ordered(p)
            p.cmd('script-message-to','viewer_audio','next');ready(p,expected[(expected.index(name)+1)%3])
            p.cmd('script-message-to','viewer_audio','previous');ready(p,name)
            p.cmd('seek',.75,'absolute+exact');p.wait(lambda:abs((p.prop('time-pos') or 0)-.75)<.15)
            report.append({'opened':name,'playlist':names(p),'ui_next_previous':True,'seek':True})
            if name==expected[0]:
                p.cmd('set_property','pause',False)
                p.wait(lambda:Path(p.prop('path') or '').name==expected[1],8)
                report[-1]['automatic_eof_next']=True
    # Explicit singleton playlists must stay single; autocreate=no is respected.
    explicit=FIX/'explicit.m3u';explicit.write_text(str(FIX/expected[0])+'\n',encoding='utf-8')
    for label,path,policy in [('explicit',explicit,'same'),('disabled',FIX/expected[0],'no')]:
        with Player(OUT/label,extra_args=['--autocreate-playlist='+policy,'--mute=yes',str(path)]) as p:
            p.wait(lambda:p.prop('audio-params'));time.sleep(.5)
            assert names(p)==expected[:1],p.prop('playlist')
            report.append({'case':label,'playlist':names(p)})
    (OUT/'playlist-report.json').write_text(json.dumps({'passed':True,'cases':report},ensure_ascii=False,indent=2),encoding='utf-8')
    print(json.dumps({'passed':True,'cases':report},ensure_ascii=False))
if __name__=='__main__':main()
