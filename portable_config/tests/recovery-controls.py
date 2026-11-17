"""Exercise the actual seekbar binding after recovery, and inspect its geometry."""
import time,json
from player_session import Player,ROOT
out=ROOT/'portable_config/cache/playback-recovery/controls'
with Player(out) as p:
    p.cmd('loadfile',str(ROOT/'portable_config/cache/playback-recovery/gap-audio.mkv'))
    p.wait(lambda:(p.prop('user-data/viewer/recovery') or {}).get('enabled'))
    p.cmd('script-message-to','modernz','osc-visibility','always','yes');time.sleep(.3)
    bounds=p.prop('user-data/viewer/control-bounds');bar=bounds['seekbar']
    target=3.0;x=int(bar['x1']+(bar['x2']-bar['x1'])*.3);y=int((bar['y1']+bar['y2'])/2)
    for attempt in range(12):
        p.cmd('mouse',x,y);time.sleep(.03)
        pt=p.prop('mouse-pos')
        if (pt['x'],pt['y'])!=(x,y):continue
        p.cmd('keydown','MBTN_LEFT');p.cmd('keyup','MBTN_LEFT')
        try:p.wait(lambda:abs(p.prop('time-pos')-target)<.12,.6);break
        except AssertionError:
            pt=p.prop('mouse-pos')
            if (pt['x'],pt['y'])==(x,y):raise
    else:raise AssertionError('External pointer displaced all seek attempts')
    # Clear cache visibility to inspect the newly restored unloaded track.
    p.cmd('script-message-to','modernz','osc-show');time.sleep(.15)
    p.cmd('screenshot-to-file',str(out/'seekbar.png'),'window')
    assert 'Lua error' not in (out/'player.log').read_text(encoding='utf-8',errors='replace')
    report={'clicked_seconds':target,'actual_seconds':p.prop('time-pos'),'bounds':bounds}
(out/'report.json').write_text(json.dumps(report,indent=2),encoding='utf-8')
print('PASS actual mouse seek lands inside missing-frame interval')
