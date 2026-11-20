"""Real demuxer/decoder lead must not leave a false unbuffered seekbar gap."""
import argparse,json,time
from pathlib import Path
import numpy as np
from PIL import Image
from player_session import Player

parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--source',type=Path,required=True)
parser.add_argument('--output',type=Path,required=True)
args=parser.parse_args();out=args.output.resolve();out.mkdir(parents=True,exist_ok=True)
reports=[]
with Player(out/'player',extra_args=['--cache=yes','--demuxer-max-back-bytes=0',
    '--demuxer-max-bytes=200KiB','--demuxer-readahead-secs=2',str(args.source.resolve())]) as p:
    p.wait(lambda:p.prop('video-params'))
    p.cmd('script-message-to','modernz','osc-visibility','always','yes')
    for target in [0,2,6]:
        if target:p.cmd('seek',target,'absolute+exact')
        p.wait(lambda:not p.prop('seeking') and abs(p.prop('time-pos')-target)<.05)
        time.sleep(.2)
        cache=p.prop('demuxer-cache-state');pos=p.prop('time-pos');duration=p.prop('duration')
        assert cache['reader-pts']-pos>.25,cache
        # Fix evidence coverage to solid gray, leaving the real cache untouched.
        health=p.prop('user-data/viewer/decode-health') or {}
        health.update(coverage=[[0,1]],runs=[])
        p.cmd('set_property','user-data/viewer/decode-health',health)
        p.cmd('script-message-to','modernz','osc-show');time.sleep(.15)
        file=out/f'position-{target}.png';p.cmd('screenshot-to-file',str(file),'window')
        a=np.asarray(Image.open(file).convert('RGB')).astype(float)
        bar=p.prop('user-data/viewer/control-bounds')['seekbar']
        y=round((bar['y1']+bar['y2'])/2);left,right=round(bar['x1']),round(bar['x2'])
        line=a[y,left:right];orange=(line[:,0]>170)&(line[:,1]>65)&(line[:,1]<175)&(line[:,2]<100)
        edge=left+int(np.where(orange)[0].max())
        # Handle radius is 40% of the full slider hitbox height by default.
        inset=(bar['y2']-bar['y1'])*.4
        x=lambda t:round(left+inset+(right-left-2*inset)*t/duration)
        start,end=edge+3,x(cache['reader-pts'])-3
        assert end>start+3,(bar,edge,cache)
        gap=a[y,start:end,:3];reference=a[y,x(cache['reader-pts'])+3:x(cache['reader-pts'])+10,:3]
        delta=abs(float(np.median(gap))-float(np.median(reference)))
        assert delta<8,('False dark gap before reader position',target,delta)
        reports.append(dict(target=target,playback=pos,reader=cache['reader-pts'],
            cache_end=cache['cache-end'],gap_pixels=end-start,gap_median=float(np.median(gap)),
            buffer_median=float(np.median(reference)),difference=delta,bar=bar))
(out/'report.json').write_text(json.dumps(reports,indent=2),encoding='utf-8')
print(json.dumps(reports,indent=2),flush=True)
