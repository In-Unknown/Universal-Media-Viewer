"""Synthetic console: localized logs/help/cls and actual red-log clipping pixels."""
import ctypes,json,time
import numpy as np
from PIL import Image
from player_session import Player,ROOT
from window_capture import window,capture_client
out=ROOT/'portable_config/cache/runtime/console-presentation';out.mkdir(parents=True,exist_ok=True)
source=out/'synthetic.png';Image.new('RGB',(1600,1000),(70,90,110)).save(source)
with Player(out,geometry='1600x1100+20+20',isolate_input=True,extra_args=[
    '--script='+str(ROOT/'portable_config/tests/console-presentation-unit.lua'),str(source)]) as p:
 p.wait(lambda:p.prop('user-data/viewer/console-unit-pass'))
 p.wait(lambda:p.prop('user-data/viewer/mode')=='image')
 p.cmd('set_property','user-data/viewer/debug-console',True)
 def type_line(text):
  p.cmd('script-message-to','commands','type',text,str(len(text.encode('utf8'))+1),'yes')
  p.wait(lambda:(p.prop('user-data/viewer/console-layout') or {}).get('input')==text)
 def visible_text():
  return '\n'.join(row['text'] for row in (p.prop('user-data/viewer/console-layout') or {}).get('logs',[]))
 type_line('')
 diagnostic = "[vo/gpu-next/d3d11] Failed to query swap chain's output information"
 p.cmd('script-message-to','console','log',json.dumps(dict(log_id='commands>',text=diagnostic)))
 p.wait(lambda:'无法查询交换链' in visible_text())
 # Both streamed log and complete-buffer replacement share the translation path.
 p.cmd('script-message-to','console','set-log','commands>',json.dumps([
  diagnostic,
  '[cplayer] Displaying cover art. Use --no-audio-display to prevent this.']))
 p.wait(lambda:'正在显示音频封面' in visible_text())
 type_line('help seek');p.cmd('keypress','ENTER')
 p.wait(lambda:'relative' in visible_text() and '参数' in visible_text())
 type_line('cls');p.cmd('keypress','ENTER')
 p.wait(lambda:(p.prop('user-data/viewer/console-layout') or {}).get('log_rows')==0)
 assert p.prop('user-data/mpv/console/open')
 p.cmd('keypress','UP');p.wait(lambda:p.prop('user-data/viewer/console-layout')['input']=='cls')
 logs=[dict(text=('日志边界测试中文ABC '*35+'\n')*8,
            style='{\\1c&H0000FF&\\3a&HFF&\\bord0\\shad0}')]
 p.cmd('script-message-to','console','set-log','commands>',json.dumps(logs))
 hwnd=window(p.proc.pid)
 report=[]
 for n,text in enumerate(['s','print-text "'+'长命令测试 '*100+'"','see','set vol','']):
  type_line(text);time.sleep(.18)
  state=p.prop('user-data/viewer/console-layout')
  assert state['log_bottom']<=state.get('completion_top',state['input_top'])
  assert state.get('completion_bottom',state['log_bottom'])<=state['input_top']
  frame=capture_client(hwnd);pixels=np.asarray(frame)
  frame.save(out/('layout-'+str(n)+'.png'))
  red=(pixels[:,:,0]>180)&(pixels[:,:,1]<90)&(pixels[:,:,2]<90)
  yy,xx=np.where(red)
  assert len(xx)>30,('Synthetic red log not rendered',{k:v for k,v in state.items() if k not in ('logs','input')})
  assert int(yy.max())<=state['log_bottom']+1,(int(yy.max()),state)
  frame.save(out/('layout-'+str(n)+'.png'))
  report.append(dict(case=n,red_bottom=int(yy.max()),log_bottom=state['log_bottom'],input_top=state['input_top']))
 p.cmd('keypress','Shift+UP');p.wait(lambda:p.prop('user-data/viewer/console-layout')['log_offset']==1)
 p.cmd('keypress','Shift+DOWN');p.wait(lambda:p.prop('user-data/viewer/console-layout')['log_offset']==0)
 # Reflow at a smaller window must retain the same region ordering.
 ctypes.windll.user32.SetWindowPos(hwnd,0,20,20,740,520,0x14)
 p.wait(lambda:p.prop('osd-dimensions')['w']<800)
 type_line('s');time.sleep(.15)
 state=p.prop('user-data/viewer/console-layout')
 assert state['log_bottom']<=state.get('completion_top',state['input_top'])
 assert state.get('completion_bottom',state['log_bottom'])<=state['input_top']
 type_line('cls');p.cmd('keypress','ENTER')
 p.wait(lambda:p.prop('user-data/viewer/console-layout')['log_rows']==0)
 (out/'report.json').write_text(json.dumps(report,indent=2),encoding='utf8')
 print('PASS startup translations, Chinese help, cls/history, cached wrapping, UTF-8 input, disjoint actual pixels and resize')
