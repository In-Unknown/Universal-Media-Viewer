"""Full-config NCM playback parity, seeking, sidecar lyrics and spectrum timing."""
import argparse, ctypes, hashlib, json, time
from pathlib import Path
from player_session import Player, ROOT

def main():
    ap=argparse.ArgumentParser();ap.add_argument('--sample',type=Path,required=True);ap.add_argument('--out',type=Path,required=True);args=ap.parse_args()
    out=args.out.resolve();out.mkdir(parents=True,exist_ok=True)
    baseline=out/'reference.mp3';assert baseline.exists(),'Run media-source.py first'
    before=hashlib.sha256(args.sample.read_bytes()).hexdigest();report={'loads':[]}
    service_pid=None
    with Player(out/'player') as p:
        p.cmd('set_property','mute',True)
        p.cmd('set_property','user-data/viewer/debug-info',True)
        def layout():return p.prop('user-data/viewer/audio-layout') or {}
        def status():return layout().get('spectrum_window') or {}
        for name,path in [('ncm-cold',args.sample),('mp3-reference',baseline),('ncm-warm',args.sample)]:
            p.cmd('set_property','pause',True)
            start=time.perf_counter();p.cmd('loadfile',str(path))
            p.wait(lambda:p.prop('path')==str(path) and p.prop('audio-params'),10)
            playable=time.perf_counter()
            p.wait(lambda:layout().get('path')==str(path) and layout().get('title')=='贝多芬：月光奏鸣曲 第三乐章' and layout().get('cover'),10)
            art=time.perf_counter()
            if name.startswith('ncm'):
                assert layout()['lyrics'] and layout()['lyric_count']>0,layout()
                assert p.prop('path')==str(args.sample)
                service=p.prop('user-data/viewer/media-source-service');assert service and service['pid'];service_pid=service['pid']
            p.cmd('set_property','pause',False)
            p.wait(lambda:(p.prop('time-pos') or 0)>.1,5)
            p.cmd('set_property','pause',True)
            spectrum_start=time.perf_counter()
            if layout().get('target')!='info':p.cmd('script-message-to','viewer_audio','toggle-info')
            p.wait(lambda:layout().get('target')=='info' and layout().get('progress')==1,5)
            p.wait(lambda:status().get('ready',0)>0 and not status().get('refining',True),15)
            spectrum_done=time.perf_counter()
            assert status()['errors']==0,status()
            entry={'name':name,'playable_ms':round((playable-start)*1000,2),'cover_ms':round((art-start)*1000,2),'spectrum_ms':round((spectrum_done-spectrum_start)*1000,2),'lyrics':layout().get('lyric_count'),'spectrum':status(),'metadata':p.prop('metadata'),'audio':p.prop('audio-params'),'tracks':p.prop('track-list')}
            for position in (123,350,0):
                seek_start=time.perf_counter();p.cmd('seek',position,'absolute+exact')
                p.wait(lambda:abs((p.prop('time-pos') or 0)-position)<.15,5)
                p.wait(lambda:abs(status().get('position',-100)-position)<.2 and status().get('ready',0)>0 and not status().get('refining',True),15)
                assert status()['errors']==0,status()
                entry.setdefault('seeks',[]).append({'seconds':position,'with_spectrum_ms':round((time.perf_counter()-seek_start)*1000,2)})
            if name=='ncm-warm':
                p.wait(lambda:layout().get('progress')==1)
                p.cmd('screenshot-to-file',str(out/'ncm-info.png'),'window')
            report['loads'].append(entry)
            print(json.dumps({k:v for k,v in entry.items() if k in ('name','playable_ms','cover_ms','spectrum_ms','seeks')},ensure_ascii=False),flush=True)
        # Rapid superseding loads must keep the final source and its own metadata.
        for path in [args.sample,baseline,args.sample,baseline,args.sample]:p.cmd('loadfile',str(path))
        p.wait(lambda:p.prop('path')==str(args.sample) and layout().get('cover') and layout().get('lyrics'),10)
        for fmt in ('flac','mp3'):
            fixture=out/f'fixture-{fmt}.ncm';p.cmd('loadfile',str(fixture))
            p.wait(lambda:p.prop('path')==str(fixture) and layout().get('path')==str(fixture) and p.prop('file-format')==fmt and layout().get('title')=='加载器测试' and layout().get('cover'),10)
            assert layout().get('lyrics') and layout().get('lyric_count',0)>0,layout()
            assert p.prop('file-format')==fmt
        report['service_pid']=service_pid
        # Keep the player's normal keep-open behavior, then explicitly unload.
        p.cmd('set_property','loop-file','no');p.cmd('set_property','loop-playlist','no')
        p.cmd('set_property','pause',False)
        p.wait(lambda:p.prop('eof-reached'),8)
        p.cmd('stop');p.wait(lambda:p.prop('idle-active'),5)
    # Helper is owned by this player, not a persistent background service.
    k=ctypes.WinDLL('kernel32',use_last_error=True)
    k.OpenProcess.argtypes=[ctypes.c_ulong,ctypes.c_int,ctypes.c_ulong];k.OpenProcess.restype=ctypes.c_void_p
    k.CloseHandle.argtypes=[ctypes.c_void_p]
    k.WaitForSingleObject.argtypes=[ctypes.c_void_p,ctypes.c_ulong]
    handle=k.OpenProcess(0x100000,False,service_pid)
    if handle:
        try:assert k.WaitForSingleObject(handle,5000)==0,'Media source survived player exit'
        finally:k.CloseHandle(handle)
    assert hashlib.sha256(args.sample.read_bytes()).hexdigest()==before
    log=(out/'player/player.log').read_text(encoding='utf-8',errors='replace')
    assert 'Lua error' not in log and 'stack traceback' not in log
    report.update(passed=True,source_unchanged=True,helper_released=True)
    (out/'player-report.json').write_text(json.dumps(report,ensure_ascii=False,indent=2),encoding='utf-8')
    print(json.dumps({'passed':True,'loads':[{k:v for k,v in r.items() if k in ('name','playable_ms','cover_ms','spectrum_ms','lyrics','seeks')} for r in report['loads']]},ensure_ascii=False))

if __name__=='__main__':main()
