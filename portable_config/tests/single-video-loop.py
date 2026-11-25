"""Two natural loops of the supplied synthetic video, without reopening its decoder."""
import json,statistics,time
from player_session import Player,ROOT
out=ROOT/'portable_config/cache/runtime/single-video-loop'
source=ROOT/'portable_config/cache/native-build/viewer-scene-test/media/source.mp4'
with Player(out,geometry='1100x800+20+20',isolate_input=True,extra_args=[
    '--pause=no','--script='+str(ROOT/'portable_config/tests/loop-observer.lua'),str(source)]) as p:
 p.wait(lambda:p.prop('user-data/viewer/mode')=='video' and p.prop('playlist-count')==1)
 p.wait(lambda:p.prop('loop-file')=='inf' and p.prop('loop-playlist')=='inf')
 p.wait(lambda:(p.prop('user-data/viewer/loop-probe') or {}).get('loads')==1)
 start=time.perf_counter();positions=[];commands=[];restarts=0;previous=None
 while time.perf_counter()-start<5.0:
  before=time.perf_counter();pos=p.prop('time-pos');commands.append((time.perf_counter()-before)*1000)
  if isinstance(pos,(float,int)):
   if previous is not None and pos<previous-1:restarts+=1
   previous=pos;positions.append(pos)
  time.sleep(.03)
 probe=p.prop('user-data/viewer/loop-probe')
 report={'loops_observed':restarts,'starts':probe['starts'],'loads':probe['loads'],
         'command_p95_ms':sorted(commands)[int(.95*(len(commands)-1))],
         'command_worst_ms':max(commands),'samples':len(positions)}
 assert restarts>=2 and probe['starts']==1 and probe['loads']==1,report
 assert report['command_p95_ms']<60 and report['command_worst_ms']<300,report
 p.cmd('loadfile',str(source),'append')
 p.wait(lambda:p.prop('playlist-count')==2 and p.prop('loop-file') in (False,'no'))
 p.cmd('playlist-remove',1)
 p.wait(lambda:p.prop('playlist-count')==1 and p.prop('loop-file')=='inf')
 report['multi_item_restores_list_advance']=True
 out.mkdir(parents=True,exist_ok=True)
 (out/'report.json').write_text(json.dumps(report,indent=2),encoding='utf8')
 print('PASS single-video in-place looping and responsive IPC',json.dumps(report))
