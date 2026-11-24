"""Presented revisit of a real large source; no copies or edits to user media."""
import argparse,json,time
from pathlib import Path
import numpy as np
from player_session import Player,ROOT
from window_capture import capture_client,window
from large_image_reference import source_pixels
p=argparse.ArgumentParser();p.add_argument('--source',type=Path,required=True);p.add_argument('--neighbor',type=Path,required=True)
args=p.parse_args();out=ROOT/'portable_config/cache/runtime/neighbor-large-cache';out.mkdir(parents=True,exist_ok=True)
assert args.source.parent==args.neighbor.parent
lst=out/'list.m3u';lst.write_text(str(args.source)+'\n'+str(args.neighbor),encoding='utf8')
report=[]
with Player(out/'player',geometry='1100x800+20+20',isolate_input=True,extra_args=['--target-trc=srgb',str(lst)]) as p:
    p.wait(lambda:(p.prop('user-data/viewer/image-stream-status') or {}).get('phase')=='viewport',90)
    p.cmd('script-message-to','viewer_ui','actual-size');time.sleep(.5)
    info=p.prop('user-data/viewer/image-stream');opts=p.prop('glsl-shader-opts');prefix=info['shader_prefix']+'/'
    d=p.prop('osd-dimensions');top=round(d['h']*p.prop('video-margin-ratio-top'));cw=d['w'];ch=d['h']-top-round(d['h']*p.prop('video-margin-ratio-bottom'))
    sx=float(opts[prefix+'span_x']);sy=float(opts[prefix+'span_y']);cx=float(opts[prefix+'center_x']);cy=float(opts[prefix+'center_y'])
    px=cw//2-64;py=ch//2-48
    x=round(((-cx)/sx+.5)*info['width'])+px;y=round(((-cy)/sy+.5)*info['height'])+py
    reference=source_pixels(args.source,x,y,128,96).astype(int)
    hwnd=p.wait(lambda:window(p.proc.pid))
    def pixels():return np.asarray(capture_client(hwnd))[top+py:top+py+96,px:px+128,:3].astype(int)
    p.wait(lambda:np.abs(pixels()-reference).max()<=1,15)
    original=pixels()
    for cycle in range(3):
        p.cmd('playlist-next','force');p.wait(lambda:(p.prop('user-data/viewer/metadata') or {}).get('path')==str(args.neighbor),20)
        if (p.prop('user-data/viewer/image-stream') or {}).get('active'):
            p.wait(lambda:(p.prop('user-data/viewer/image-stream-status') or {}).get('phase')=='viewport',30)
        time.sleep(.35)
        other=pixels();start=time.perf_counter();p.cmd('playlist-prev','force');errors=[]
        while time.perf_counter()-start<5:
            actual=pixels();ea=int(np.abs(actual-original).max());eb=int(np.abs(actual-other).max());errors.append(min(ea,eb))
            if ea<=1:break
        assert ea<=1,('detail lost',ea)
        first_exact_ms=(time.perf_counter()-start)*1000
        assert max(errors)<=1,('intermediate frame',errors)
        assert p.prop('user-data/viewer/image-stream')['shader']==info['shader']
        p.wait(lambda:(p.prop('user-data/viewer/image-stream-status') or {}).get('connections',0)>=cycle+2,15)
        report.append({'first_exact_ms':first_exact_ms,'worker_ready_ms':(time.perf_counter()-start)*1000,'errors':errors,'status':p.prop('user-data/viewer/image-stream-status')})
    assert 'Lua error' not in (out/'player/player.log').read_text(encoding='utf8',errors='replace')
(out/('report-'+args.source.suffix.lstrip('.')+'.json')).write_text(json.dumps({'source':str(args.source),'neighbor':str(args.neighbor),'cases':report},indent=2),encoding='utf8');print(json.dumps(report))
