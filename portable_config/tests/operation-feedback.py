import time,json
from player_session import ROOT,Player
out=ROOT/'portable_config/cache/runtime/operation-feedback'
with Player(out,extra_args=[str(ROOT/'portable_config/cache/runtime/navigation-performance/000.png')]) as p:
 p.wait(lambda:p.prop('video-params/w')==960)
 p.cmd('script-message-to','viewer_feedback','operation-start','test','正在执行测试…')
 time.sleep(2);assert not (p.prop('user-data/viewer/toast') or {}).get('active')
 time.sleep(.8);assert (p.prop('user-data/viewer/toast') or {}).get('text')=='正在执行测试…'
 time.sleep(2.5);assert (p.prop('user-data/viewer/toast') or {}).get('active')
 p.cmd('script-message-to','viewer_feedback','operation-end','test','测试完成')
 p.wait(lambda:(p.prop('user-data/viewer/toast') or {}).get('text')=='测试完成')
 print(json.dumps(dict(delay_2_5s=True,persistent=True,completion=True)))
