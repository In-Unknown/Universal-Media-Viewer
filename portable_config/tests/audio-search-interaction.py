"""Focused synthetic audio search hover, focus and text cursor check."""
import time
import numpy as np
from player_session import Player,ROOT
from window_capture import window,capture_client
out=ROOT/'portable_config/cache/runtime/audio-search-interaction'
source=ROOT/'portable_config/cache/runtime/flatten-playlist/source.wav'
with Player(out,geometry='1100x800+20+20',extra_args=[str(source)]) as p:
 p.wait(lambda:p.prop('user-data/viewer/mode')=='audio')
 p.wait(lambda:(p.prop('user-data/viewer/audio-layout') or {}).get('path')==str(source))
 p.cmd('script-message-to','viewer_audio','toggle-playlist')
 state=p.wait(lambda:(p.prop('user-data/viewer/audio-layout') or {}).get('drawer')=='playlist'
              and (p.prop('user-data/viewer/audio-layout') or {}).get('progress',0)>.99
              and p.prop('user-data/viewer/audio-layout'))
 search=next(b for b in state['buttons'] if b['name']=='search')
 x,y=int(search['x']+search['w']/2),int(search['y']+search['h']/2)
 hwnd=window(p.proc.pid)
 p.cmd('mouse',int(search['x']-4),y);time.sleep(.22)
 before=np.asarray(capture_client(hwnd))
 p.cmd('mouse',x,y)
 p.wait(lambda:p.prop('user-data/viewer/cursor')=='text')
 time.sleep(.22)
 hover=np.asarray(capture_client(hwnd))
 region=(slice(int(search['y'])+3,int(search['y']+search['h'])-3),
         slice(int(search['x'])+5,int(search['x']+search['w'])-5))
 difference=np.abs(hover[region].astype('int16')-before[region].astype('int16')).mean()
 assert difference>1,('No visible hover change',difference)
 p.cmd('keypress','MBTN_LEFT')
 time.sleep(.22)
 focused=np.asarray(capture_client(hwnd))
 border=(slice(int(search['y']),int(search['y'])+3),slice(int(search['x'])+8,int(search['x']+search['w'])-8))
 focus_difference=np.abs(focused[border].astype('int16')-hover[border].astype('int16')).mean()
 assert focus_difference>1,('No visible focus change',focus_difference)
 p.cmd('mouse',int(search['x']-4),y)
 p.wait(lambda:p.prop('user-data/viewer/cursor')=='arrow')
 p.cmd('mouse',x,y);p.cmd('keypress','x')
 time.sleep(.18)
 with_query=np.asarray(capture_client(hwnd))
 p.cmd('mouse',x,int(search['y']-18));p.cmd('keypress','MBTN_LEFT')
 p.wait(lambda:p.prop('user-data/viewer/audio-layout')['search_focused'] is False)
 time.sleep(.22)
 blurred=np.asarray(capture_client(hwnd))
 p.cmd('keypress','z');time.sleep(.12)
 after_key=np.asarray(capture_client(hwnd))
 field=(slice(int(search['y'])+4,int(search['y']+search['h'])-4),
        slice(int(search['x'])+8,int(search['x']+search['w'])-8))
 assert np.abs(with_query[field].astype('int16')-hover[field].astype('int16')).mean()>.4
 remaining=float(np.abs(blurred[field].astype('int16')-after_key[field].astype('int16')).mean())
 assert remaining<.2, ('Search field changed after blur',remaining)
 print('PASS audio search hover/focus pixels and text/arrow cursor',round(float(difference),2),round(float(focus_difference),2))
