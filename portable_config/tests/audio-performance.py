"""Item 19: no static-page redraw loop; bounded cost during drawer motion."""
import json,time,statistics
from player_session import Player,ROOT
out=ROOT/'portable_config/cache/audio-performance'
media=ROOT/'portable_config/cache/media-compatibility/cover.mp3'
assert media.exists()
with Player(out) as p:
    p.cmd('set_property','user-data/viewer/debug-info',True)
    p.cmd('loadfile',str(media));p.wait(lambda:(p.prop('user-data/viewer/audio-layout') or {}).get('cover'))
    p.cmd('mouse',-100,-100);time.sleep(1.2)
    start=p.prop('user-data/viewer/audio-layout')['perf']['renders']
    time.sleep(1.2)
    idle=p.prop('user-data/viewer/audio-layout')['perf']['renders']-start
    assert idle<12,('unexpected paused redraw loop',idle)
    samples=[]
    for _ in range(3):
        p.cmd('script-message-to','viewer_audio','toggle-info')
        end=time.monotonic()+.38
        while time.monotonic()<end:
            data=p.prop('user-data/viewer/audio-layout')
            samples.append(data['render_ms']);time.sleep(.016)
        p.cmd('keypress','ESC');time.sleep(.25)
    report={'paused_renders_over_1_2s':idle,'drawer_render_ms_median':statistics.median(samples),'drawer_render_ms_max':max(samples),'samples':len(samples)}
    assert statistics.median(samples)<16.7,report
    (out/'report.json').write_text(json.dumps(report,indent=2),encoding='utf-8')
print(json.dumps(report,indent=2))
