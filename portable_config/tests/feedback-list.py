"""Independent notice lifetimes through an isolated production player."""
import time
from PIL import Image
from player_session import Player, ROOT
out=ROOT/'portable_config/cache/runtime/feedback-list';out.mkdir(parents=True,exist_ok=True)
Image.new('RGB',(800,600),(40,70,90)).save(out/'sample.png')
with Player(out/'player',isolate_input=True,extra_args=[str(out/'sample.png')]) as p:
 p.wait(lambda:p.prop('user-data/viewer/mode')=='image');time.sleep(.4)
 def send(*args):p.cmd('script-message-to','viewer_feedback',*args)
 def states():return p.prop('user-data/viewer/toasts') or []
 def get(id):return next((s for s in states() if s['id']==id),None)
 send('operation-start','a','处理中A','0');send('operation-start','b','处理中B','0.1')
 p.wait(lambda:get('operation:a') and get('operation:b'));time.sleep(.3)
 send('toast','临时提示','0.5','temporary')
 p.wait(lambda:get('temporary'))
 assert [s['id'] for s in states()]==['operation:a','operation:b','temporary']
 assert get('temporary')['y']>get('operation:b')['y']
 p.wait(lambda:not get('temporary'))
 time.sleep(2.3)
 assert get('operation:a')['persistent'] and get('operation:b')['persistent']
 print('PASS independent concurrent operations survive ordinary toast expiry',flush=True)
 send('operation-end','a','任务A完成');p.wait(lambda:get('operation:a')['text']=='任务A完成')
 assert get('operation:a')['progress']>.95 and not get('operation:a')['persistent']
 assert states()[0]['id']=='operation:a'
 p.wait(lambda:not get('operation:a'));assert get('operation:b')
 print('PASS completion replaces the same slot without replaying entrance',flush=True)
 send('operation-start','late','不应该显示','0.3');send('operation-end','late','')
 time.sleep(.4);assert not get('operation:late')
 send('toast','手动关闭提示','persistent','manual');p.wait(lambda:get('manual'))
 send('toast-dismiss','manual');p.wait(lambda:not get('manual'))
 send('operation-end','b','任务B失败');p.wait(lambda:get('operation:b')['text']=='任务B失败')
 print('PASS delayed cancellation, explicit dismissal and failure replacement',flush=True)
 for i in range(3):send('toast','重复提示','persistent',f'repeat-{i}')
 send('toast','重复提示','0.5','repeat-3')
 p.wait(lambda:len([s for s in states() if s['text']=='重复提示'])==1
        and next(s for s in states() if s['text']=='重复提示')['count']==4)
 p.wait(lambda:len([s for s in states() if s['text']=='重复提示'])==1
        and next(s for s in states() if s['text']=='重复提示')['count']==3)
 for i in range(3):send('toast-dismiss',f'repeat-{i}')
 p.wait(lambda:not any(s['text']=='重复提示' for s in states()))
 print('PASS repeated notices remain collapsed until the final member ends',flush=True)
 log=(out/'player/player.log').read_text(encoding='utf8',errors='replace')
 assert 'Lua error' not in log and 'stack traceback' not in log
