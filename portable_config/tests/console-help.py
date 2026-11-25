"""Focused regression: Enter, exact history, complete multiline Chinese help."""
import json,re,time
import numpy as np
from PIL import Image
from player_session import Player,ROOT
from window_capture import window,capture_client
out=ROOT/'portable_config/cache/runtime/console-help';out.mkdir(parents=True,exist_ok=True)
source=out/'synthetic.png';Image.new('RGB',(1600,1000),(50,60,70)).save(source)
with Player(out,geometry='1600x1100+20+20',isolate_input=True,extra_args=[str(source)]) as p:
 p.wait(lambda:p.prop('user-data/viewer/mode')=='image')
 p.cmd('set_property','user-data/viewer/debug-console',True)
 def state():return p.prop('user-data/viewer/console-layout') or {}
 def visible():return '\n'.join(row['text'] for row in state().get('logs',[]))
 def type_line(text):
  p.cmd('script-message-to','commands','type',text,str(len(text)+1),'yes')
  p.wait(lambda:state().get('input')==text)
  # Let fuzzy suggestions arrive before Enter: this triggered the corruption.
  time.sleep(.15)
 def collect():
  seen=set()
  for _ in range(120):
   s=state();seen.update(row['text'] for row in s.get('logs',[]))
   if not s.get('overflow_top'):return seen
   old=s['log_offset'];p.cmd('keypress','WHEEL_UP')
   p.wait(lambda:state().get('log_offset',old)>old)
  raise AssertionError('Help did not reach its first line')
 expected={cmd['name'] for cmd in p.prop('command-list')}|{'help','cls'}
 results=[]
 for request in ('help all','help'):
  type_line('cls');p.cmd('keypress','ENTER');p.wait(lambda:state().get('log_rows')==0)
  type_line(request);p.cmd('keypress','ENTER')
  p.wait(lambda:state().get('input')=='' and '完整列表结束' in visible())
  if request=='help all':
   time.sleep(.1);frame=capture_client(window(p.proc.pid));frame.save(out/'help-start.png')
   a=np.asarray(frame);s=state();crop=a[int(s['log_top']):int(s['log_bottom']),:,:3]
   textrows=np.all(crop>190,axis=2).any(axis=1)
   bands=int(np.count_nonzero(np.diff(np.r_[False,textrows,False].astype(int))==1))
   assert bands>=4,('Help not rendered on multiple lines',bands)
  lines=collect()
  assert any('命令行中文帮助' in line for line in lines)
  assert '使用方法：' in lines and any('•' in line for line in lines)
  actual={m.group(1) for line in lines if (m:=re.match(r'^\s*\d+\. ([\w-]+) —— ',line))}
  assert actual==expected,dict(missing=sorted(expected-actual),extra=sorted(actual-expected))
  assert any('完整列表结束' in line for line in lines)
  assert not any('…' in line for line in lines)
  p.cmd('keypress','UP');p.wait(lambda:state().get('input')==request)
  p.cmd('keypress','DOWN');p.wait(lambda:state().get('input')=='')
  results.append(dict(request=request,commands=len(actual),history_exact=True))
 type_line('help seek');p.cmd('keypress','ENTER')
 p.wait(lambda:state().get('input')=='' and state().get('log_offset')==0)
 lines=collect()
 assert any('seek ——' in line for line in lines)
 assert '参数：' in lines and '示例（每行可单独输入）：' in lines
 assert '  • seek 10 relative' in lines and '  • seek 90 absolute' in lines
 type_line('help not-a-command');p.cmd('keypress','ENTER')
 p.wait(lambda:'没有匹配 "not-a-command"' in visible())
 p.cmd('keypress','UP');p.wait(lambda:state().get('input')=='help not-a-command')
 p.cmd('keypress','DOWN');p.wait(lambda:state().get('input')=='')
 type_line('help all');p.cmd('keypress','ENTER')
 p.wait(lambda:state().get('log_offset',0)==0 and '完整列表结束' in visible())
 type_line('print-text "新命令输出"');p.cmd('keypress','ENTER')
 p.wait(lambda:'新命令输出' in visible())
 assert state()['log_offset']==0,'Ordinary command stayed on an older help page'
 p.cmd('keypress','Shift+UP');p.wait(lambda:state().get('log_offset',0)>0)
 type_line('print-text "异步日志跟随"');p.cmd('keypress','ENTER')
 p.wait(lambda:state().get('log_offset',-1)==0 and '异步日志跟随' in visible())
 p.cmd('script-message-to','console','log',json.dumps({'log_id':'commands>','text':'延迟到达的输出'}))
 p.wait(lambda:state().get('log_offset',-1)==0 and '延迟到达的输出' in visible())
 (out/'report.json').write_text(json.dumps(results,ensure_ascii=False,indent=2),encoding='utf8')
 print('PASS',json.dumps(results,ensure_ascii=False),'multiline pixels, separate examples, unmatched text unchanged')
