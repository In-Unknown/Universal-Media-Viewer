"""Real metadata, spectrum and native covers with system FFmpeg absent from PATH."""
import json, os, subprocess
from pathlib import Path
from player_session import Player, ROOT

OUT=ROOT/'portable_config/cache/portable-tools-test'
TOOLS=ROOT/'portable_config/windows/ffmpeg/bin'

def run(args):
    return subprocess.check_output(list(map(str,args)),stderr=subprocess.PIPE,timeout=30,creationflags=subprocess.CREATE_NO_WINDOW)

def main():
    OUT.mkdir(parents=True,exist_ok=True)
    old=os.environ.get('PATH','')
    os.environ['PATH']=str(Path(os.environ['SystemRoot'])/'System32')
    sample=OUT/'portable.mp3'
    # Media inside app cache is deliberately rejected by the cover worker.
    cover_sample=ROOT/'portable_config/tests/portable-tools-fixture.mp3'
    try:
        for name in ('ffmpeg','ffprobe'):
            assert b'8.1.2' in run([TOOLS/(name+'.exe'),'-version'])
        run([TOOLS/'ffmpeg.exe','-v','error','-y','-f','lavfi','-i','sine=duration=4',
             '-f','lavfi','-i','testsrc2=size=128x128:rate=1','-map','0:a','-map','1:v',
             '-c:a','libmp3lame','-c:v','png','-frames:v','1','-disposition:v','attached_pic',
             '-metadata','title=Portable tools','-metadata','artist=Fixture',sample])
        with Player(OUT/'player',extra_args=['--mute=yes']) as p:
            p.cmd('set_property','user-data/viewer/debug-info',True)
            p.cmd('loadfile',str(sample))
            def layout():return p.prop('user-data/viewer/audio-layout') or {}
            p.wait(lambda:layout().get('title')=='Portable tools' and layout().get('cover'),12)
            p.cmd('script-message-to','viewer_audio','toggle-info')
            p.wait(lambda:(layout().get('spectrum_window') or {}).get('ready',0)>0,15)
            assert layout()['spectrum_window']['errors']==0
        log=(OUT/'player/player.log').read_text(encoding='utf-8',errors='replace')
        assert 'stack traceback' not in log
        assert 'ffmpeg/bin/ffmpeg.exe' in log.replace('\\','/')
        assert 'ffmpeg/bin/ffprobe.exe' in log.replace('\\','/')
        cover_sample.write_bytes(sample.read_bytes())
        worker=ROOT/'portable_config/windows/cover-worker.exe'
        run([worker,'--fallback',cover_sample])
        icon=Path(run([worker,'--icon',cover_sample]).decode('utf-8'))
        assert icon.is_file()
        assert icon.with_suffix('.kind').read_text(encoding='utf-16le')=='audio'
        report={'passed':True,'path':'Windows System32 only','bundled_executables':True,
                'metadata':True,'artwork':True,'spectrum':True,'native_cover_worker':True}
        (OUT/'report.json').write_text(json.dumps(report,indent=2),encoding='utf-8')
        print(json.dumps(report))
    finally:
        os.environ['PATH']=old
        cover_sample.unlink(missing_ok=True)
        sample.unlink(missing_ok=True)

if __name__=='__main__':main()
