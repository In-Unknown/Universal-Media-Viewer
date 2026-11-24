"""Retained tiled transport must never become a native image during preloading."""
import argparse,json,time,re
from pathlib import Path
import numpy as np
from PIL import Image
from player_session import Player,ROOT
from window_capture import window,capture_client

parser=argparse.ArgumentParser()
parser.add_argument('--source',type=Path)
parser.add_argument('--neighbor',type=Path)
parser.add_argument('--legacy-handoff',action='store_true',help='Reproduce old early shader replacement in the test process only')
parser.add_argument('--maximize',action='store_true')
args=parser.parse_args()
out=ROOT/'portable_config/cache/runtime/packet-handoff'/('legacy' if args.legacy_handoff else 'fixed')
if args.source:out=out/('real-max' if args.maximize else 'real')
out.mkdir(parents=True,exist_ok=True)
if args.source:
    source=args.source;neighbor=args.neighbor;assert neighbor and source.parent==neighbor.parent
else:
    yy,xx=np.mgrid[:1200,:1600]
    pixels=np.stack([(xx*7+yy*3)%256,(xx+yy*11)%256,(xx*19+yy)%256],2).astype('uint8')
    source=out/'source.tif';Image.fromarray(pixels).save(source)
    neighbor=out/'next.png';Image.fromarray(pixels[::2,::2,::-1]).save(neighbor)
playlist=out/'list.m3u';playlist.write_text(str(source)+'\n'+str(neighbor),encoding='utf8')
hook=out/'handoff-hold.lua'
legacy=out/'legacy-native.glsl'
code=(ROOT/'portable_config/shaders/viewer-image-transform.glsl').read_text(encoding='utf8')
code=re.sub(r'    if\(packet\)\{.*?\n    \}', '', code, count=1, flags=re.S)
code=code.replace('    if(imageLoad(VIEWER_FRAME_SOURCE,ivec2(0)).z>0.5)return HOOKED_tex(HOOKED_pos);','')
legacy.write_text(code,encoding='utf8')
hook.write_text('''mp.add_hook('on_preloaded',80,function(h)
    if not mp.get_property_native('user-data/test/hold') then return end
    h:defer()
    if mp.get_property_native('user-data/test/legacy') then
        mp.set_property_native('glsl-shaders',{mp.get_property_native('user-data/test/legacy-shader')})
    end
    mp.set_property_native('user-data/test/holding',true)
    mp.add_timeout(1.2,function()
        mp.set_property_native('user-data/test/holding',false);h:cont()
    end)
end)
''',encoding='utf8')
report=[]
with Player(out/'player',geometry='1100x800+20+20',isolate_input=True,
            extra_args=['--script='+str(hook),'--target-trc=srgb',str(playlist)]) as p:
    p.wait(lambda:(p.prop('user-data/viewer/image-stream-status') or {}).get('phase')=='viewport',90)
    hwnd=p.wait(lambda:window(p.proc.pid))
    if args.maximize:p.cmd('set_property','window-maximized',True);time.sleep(.4)
    p.cmd('script-message-to','viewer_ui','actual-size');time.sleep(.4)
    def sample():
        frame=np.asarray(capture_client(hwnd))[:,:,:3]
        # Cover the whole canvas at a regular grid, including multiple packet
        # rows/columns. Exclude chrome and its intentionally changing labels.
        d=p.prop('osd-dimensions');top=round(d['h']*p.prop('video-margin-ratio-top'))
        bottom=round(d['h']*p.prop('video-margin-ratio-bottom'))
        return frame[top+12:d['h']-bottom-12:5,12:d['w']-12:5].astype(int)
    old=sample()
    p.cmd('set_property','user-data/test/legacy',args.legacy_handoff)
    p.cmd('set_property','user-data/test/legacy-shader',str(legacy))
    for cycle in range(1 if args.legacy_handoff else 8):
        p.cmd('set_property','user-data/test/hold',True)
        p.cmd('playlist-next','force');p.wait(lambda:p.prop('user-data/test/holding'),10)
        held=[]
        for _ in range(8):held.append(sample());time.sleep(.015)
        errors=[int(np.abs(frame-old).max()) for frame in held]
        if max(errors)>2:
            Image.fromarray(held[errors.index(max(errors))].astype('uint8')).save(out/'transition-failure.png')
            Image.fromarray(old.astype('uint8')).save(out/'expected.png')
        if args.legacy_handoff:
            assert max(errors)>30,('Legacy failure did not reproduce',errors)
            report.append({'reproduced':True,'errors':errors});break
        assert max(errors)<=2,('Retained packet was not rendered as the outgoing photo',cycle,errors)
        p.wait(lambda:not p.prop('user-data/test/holding'))
        p.wait(lambda:(p.prop('user-data/viewer/metadata') or {}).get('path')==str(neighbor))
        time.sleep(.12);native=sample()
        assert not np.array_equal(native,old),'Native image never arrived'
        p.cmd('set_property','user-data/test/hold',False)
        p.cmd('playlist-prev','force');p.wait(lambda:(p.prop('user-data/viewer/metadata') or {}).get('path')==str(source))
        p.wait(lambda:np.abs(sample()-old).max()<=2,15)
        report.append({'cycle':cycle,'held_frames':len(held),'max_error':max(errors)})
    if not args.legacy_handoff:
        for cycle in range(8):
            p.cmd('playlist-next','force');start=time.perf_counter();errors=[]
            while time.perf_counter()-start<5:
                actual=sample()
                ea=int(np.abs(actual-old).max());eb=int(np.abs(actual-native).max())
                errors.append(min(ea,eb))
                if eb<=2:break
            assert eb<=2,('Native frame did not arrive',cycle,errors)
            assert max(errors)<=2,('Natural outgoing transition',cycle,errors)
            report.append({'natural_cycle':cycle,'samples':len(errors),'max_error':max(errors)})
            p.cmd('playlist-prev','force')
            p.wait(lambda:(p.prop('user-data/viewer/metadata') or {}).get('path')==str(source))
            p.wait(lambda:np.abs(sample()-old).max()<=2,15)
    log=(out/'player/player.log').read_text(encoding='utf8',errors='replace')
    assert 'Lua error' not in log and 'Failed executing hook' not in log
(out/'report.json').write_text(json.dumps(report,indent=2),encoding='utf8')
print(json.dumps(report))
