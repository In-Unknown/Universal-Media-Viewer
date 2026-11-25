"""Numeric presentation metrics for a supplied image; no screenshots/pixel reads."""
from pathlib import Path
import sys,time,json,statistics,os
ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/'portable_config/tests'))
from player_session import Player
out=ROOT/'portable_config/cache/native-build/source-zoom-metrics'
source=Path(sys.argv[1]);exe=Path(os.environ.get('MPV_ZOOM_EXE',str(ROOT/'portable_config/cache/native-build/core-scene-build-runtime/mpv.exe')))
with Player(out,executable=exe,isolate_input=True,geometry='1600x1100+20+20',extra_args=['--viewer-scenes=yes',str(source)]) as p:
    p.wait(lambda:p.prop('user-data/viewer/mode')=='image')
    p.wait(lambda:p.cmd('viewer-scene-status')['window-shown']);time.sleep(.25)
    dims=p.prop('video-params');before=p.cmd('viewer-scene-status');start=time.perf_counter();times=[]
    for i in range(48):
        time.sleep(max(0,start+i/24-time.perf_counter()));a=time.perf_counter()
        p.cmd('script-message-to','viewer_ui','zoom-center',str(.07 if (i//12)%2==0 else -.07))
        times.append((time.perf_counter()-a)*1000)
    time.sleep(.35);after=p.cmd('viewer-scene-status');seconds=time.perf_counter()-start
    result=dict(width=dims.get('w'),height=dims.get('h'),seconds=seconds,
        native_presentations=after['presented_frames']-before['presented_frames'],
        native_render_changes=after['presented_render_changes']-before['presented_render_changes'],
        ui_revisions=after['accepted']-before['accepted'],command_p95_ms=sorted(times)[int(len(times)*.95)],
        capture=False)
    assert result['native_render_changes']>70,result
    print(json.dumps(result),flush=True)
    (out/'metrics.json').write_text(json.dumps(result,indent=2))
