"""Compile a test-only byte adapter; exercise real video/image consumers.

Production registry and executable are never modified by this test.
"""
import json, shutil, subprocess, time, runpy
from pathlib import Path
from player_session import Player, ROOT

OUT=ROOT/'portable_config/cache/runtime/adapter-categories'
CONFIG=OUT/'config'
FIX=OUT/'fixtures'
WIN=ROOT/'portable_config/windows'

def run(args):
    return subprocess.check_output(list(map(str,args)),stderr=subprocess.PIPE,timeout=40,creationflags=subprocess.CREATE_NO_WINDOW)

def setup():
    CONFIG.mkdir(parents=True,exist_ok=True);FIX.mkdir(parents=True,exist_ok=True)
    for name in ('scripts','script-modules','script-opts','icons','shaders'):
        shutil.copytree(ROOT/'portable_config'/name,CONFIG/name,dirs_exist_ok=True)
    for name in ('mpv.conf','input.conf'):shutil.copy2(ROOT/'portable_config'/name,CONFIG/name)
    dest=CONFIG/'windows';dest.mkdir(exist_ok=True)
    for name in ('viewer-window-style-v5.dll','viewer-taskbar-group-v3.dll','cover-worker.exe','decode-scan-v3.exe','media-formats.json','media-tools.json','ensure-media-tools.ps1'):
        shutil.copy2(WIN/name,dest/name)
    local_tools=dest/'ffmpeg/bin';local_tools.mkdir(parents=True,exist_ok=True)
    for name in ('ffmpeg.exe','ffprobe.exe'):
        target=local_tools/name
        if not target.exists():target.hardlink_to(WIN/'ffmpeg/bin'/name)
    libs=dest/'Icaros-3.3.6/64-bit';libs.mkdir(parents=True,exist_ok=True)
    for name in ('avcodec-ics-62.dll','avformat-ics-62.dll','avutil-ics-60.dll'):
        shutil.copy2(WIN/'Icaros-3.3.6/64-bit'/name,libs/name)
    (dest/'media-source-formats.conf').write_text('ncm=audio|ncm|NCM\nvfixture=video|fixture|Test video\nifixture=image|fixture|Test image\n',encoding='utf-8')
    (dest/'media-signatures.conf').write_text((WIN/'media-signatures.conf').read_text(encoding='utf-8')+
        '\nvfixture|video|Test video|0:5646495854555245\nifixture|image|Test image|0:4946495854555245\n',encoding='utf-8')
    run(['g++','-std=c++17','-O2','-municode','-static','-DVIEWER_SOURCE_TEST_ADAPTER','-o',dest/'media-source.exe',WIN/'media-source.cpp',WIN/'ncmdump/aes.cpp',WIN/'third-party/cjson/cJSON.cpp','-lws2_32','-lbcrypt','-lz'])
    run(['ffmpeg','-v','error','-y','-f','lavfi','-i','testsrc2=size=320x240:rate=25:duration=3','-f','lavfi','-i','sine=duration=3','-c:v','mpeg4','-c:a','aac',FIX/'02 video.mp4'])
    run(['ffmpeg','-v','error','-y','-i',FIX/'02 video.mp4','-frames:v','1',FIX/'02 image.png'])
    (FIX/'01 video.vfixture').write_bytes(b'VFIXTURE'+(FIX/'02 video.mp4').read_bytes())
    (FIX/'01 image.ifixture').write_bytes(b'IFIXTURE'+(FIX/'02 image.png').read_bytes())
    pack=runpy.run_path(str(ROOT/'portable_config/tests/media-source.py'))['pack']
    payload=run(['ffmpeg','-v','error','-f','lavfi','-i','sine=duration=2','-f','mp3','pipe:1'])
    pack(FIX/'01 audio.ncm',payload,{'musicName':'Category fixture','artist':[['Fixture',0]]})

def main():
    setup();report=[]
    for kind in ('video','image'):
        ext='vfixture' if kind=='video' else 'ifixture';path=FIX/f'01 {kind}.{ext}'
        with Player(OUT/kind,extra_args=['--config-dir='+str(CONFIG),'--autocreate-playlist=same','--mute=yes',str(path)]) as p:
            p.wait(lambda:p.prop('user-data/viewer/mode')==kind and p.prop('video-params'))
            p.wait(lambda:len(p.prop('playlist'))==2)
            names=[Path(x['filename']).name for x in p.prop('playlist')]
            assert all(kind in n for n in names),names
            assert p.prop('path')==str(path) and p.prop('stream-open-filename').startswith('http://127.0.0.1:')
            row={'kind':kind,'playlist':names,'decoded_tracks':p.prop('track-list')}
            if kind=='video':
                p.cmd('seek',1,'absolute+exact');p.wait(lambda:abs((p.prop('time-pos') or 0)-1)<.15)
                p.wait(lambda:(p.prop('user-data/viewer/decode-health') or {}).get('status')=='complete',15)
                health=p.prop('user-data/viewer/decode-health');assert health['input'].startswith('http://127.0.0.1:'),health
                p.cmd('script-message-to','viewer_ui','toggle-info')
                p.wait(lambda:(p.prop('user-data/viewer/video-spectrum-status') or {}).get('ready',0)>0,15)
                status=p.prop('user-data/viewer/video-spectrum-status');assert status['errors']==0,status
                row.update(seek=True,health=health['status'],spectrum=True)
            p.cmd('playlist-next','force')
            p.wait(lambda:p.prop('path')!=str(path) and p.prop('video-params'))
            row['next']=True;report.append(row)
    # Mixed user-authored lists are not filtered by the audio presentation layer.
    playlist=FIX/'mixed.m3u';paths=[FIX/'01 audio.ncm',FIX/'01 video.vfixture',FIX/'01 image.ifixture']
    playlist.write_text('\n'.join(map(str,paths))+'\n',encoding='utf-8')
    with Player(OUT/'mixed',extra_args=['--config-dir='+str(CONFIG),'--autocreate-playlist=same','--mute=yes',str(playlist)]) as p:
        p.wait(lambda:p.prop('audio-params'));time.sleep(1)
        assert {x['filename'] for x in p.prop('playlist')}==set(map(str,paths)),p.prop('playlist')
        report.append({'explicit_mixed_preserved':True})
    with Player(OUT/'filter',extra_args=['--config-dir='+str(CONFIG),'--autocreate-playlist=filter','--mute=yes',str(paths[0])]) as p:
        p.wait(lambda:p.prop('audio-params'));time.sleep(1)
        assert len(p.prop('playlist'))==5,p.prop('playlist')
        report.append({'filter_all_categories':True})
    for name in ('video','image','mixed','filter'):
        log=(OUT/name/'player.log').read_text(encoding='utf-8',errors='replace')
        assert 'stack traceback' not in log and 'Lua error' not in log,name
    (OUT/'report.json').write_text(json.dumps({'passed':True,'cases':report},indent=2),encoding='utf-8')
    print(json.dumps({'passed':True,'cases':report}))

if __name__=='__main__':main()
