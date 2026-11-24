import time,json
from PIL import Image
from player_session import ROOT,Player
out=ROOT/'portable_config/cache/runtime/flatten-large-feedback';root=out/'tree';root.mkdir(parents=True,exist_ok=True)
for folder in range(30):
 d=root/f'{folder:03}';d.mkdir(exist_ok=True)
 for i in range(30):Image.new('RGB',(16,16),(folder*7,i*7,90)).save(d/f'{i:03}.png')
source=root/'start.png';Image.new('RGB',(32,32),(80,120,160)).save(source)
with Player(out/'player',isolate_input=True,extra_args=[str(source)]) as p:
 p.wait(lambda:p.prop('user-data/viewer/mode')=='image',15)
 start=time.monotonic();p.cmd('script-message-to','viewer_playlist','toggle-flatten')
 p.wait(lambda:(p.prop('user-data/viewer/toast') or {}).get('text')=='正在读取文件夹并建立播放列表…',2.5)
 delay=time.monotonic()-start
 p.wait(lambda:p.prop('playlist-count')==901 and not p.prop('user-data/viewer/playlist-scanning'),30)
 assert p.prop('path')==str(source)
 print(json.dumps(dict(files=901,notice_ms=round(delay*1000),finished_ms=round((time.monotonic()-start)*1000),same_source=True)))
