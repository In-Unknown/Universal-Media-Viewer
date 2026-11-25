"""Actual native command -> VO -> complete output texture test, synthetic only.
This does not stand in for WindowOwner/DWM or full viewer migration tests.
"""
import json, sys, time
from pathlib import Path
from PIL import Image
ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/'portable_config/tests'))
from player_session import Player

out=ROOT/'portable_config/cache/native-build/scene-protocol-test'
out.mkdir(parents=True,exist_ok=True)
source=out/'source.png'
Image.new('RGB',(640,480),(25,30,40)).save(source)
exe=ROOT/'portable_config/cache/native-build/core-scene-build-runtime/mpv.exe'
with Player(out,geometry='800x600+6000+0',executable=exe,extra_args=[
 '--no-config','--load-scripts=no','--load-console=no','--osc=no',
 '--vo=gpu-next','--gpu-api=d3d11','--viewer-scenes=yes','--image-display-duration=inf',str(source)]) as p:
 p.wait(lambda:p.prop('video-out-params'))
 p.cmd('viewer-scene-enable',True)
 status=p.cmd('viewer-scene-status')
 assert status['window-owner'] and not status['window-shown']
 assert status['atomic-osd'] and not status['shader-transaction']
 def scene(revision,color='0000FF'):
  s=p.cmd('viewer-scene-status')
  return dict(protocol=1,window_epoch=s['window_epoch'],content_epoch=s['content_epoch'],
   width=s['width'],height=s['height'],dpi=s['dpi'],revision=revision,
   ass=[dict(res_x=s['width'],res_y=s['height'],z=0,
    data=r'{\an7\pos(0,0)\bord0\shad0\1c&H'+color+r'&\p1}m 80 80 l 200 80 200 200 80 200')],
   bitmaps=[dict(x=30,y=30,w=2,h=2,dw=20,dh=20,bgra_hex='FFFFFFFF'*4)])
 def presented(revision):
  p.wait(lambda:p.cmd('viewer-scene-status')['presented']==revision)
 def rejected(packet):
  try:p.cmd('viewer-scene-submit',json.dumps(packet))
  except AssertionError:return
  raise AssertionError('Invalid scene accepted')
 first=scene(1)
 assert p.cmd('viewer-scene-submit',json.dumps(first))['state']=='queued'
 presented(1)
 shot=out/'scene.png';p.cmd('screenshot-to-file',str(shot),'window')
 p.wait(shot.exists)
 im=Image.open(shot).convert('RGB')
 red=im.getpixel((140,140));white=im.getpixel((40,40))
 assert red[0]>200 and red[1]<30 and red[2]<30,red
 assert min(white)>220,white
 bad=scene(2);bad.pop('bitmaps');rejected(bad)
 assert p.cmd('viewer-scene-status')['presented']==1
 # Native resources remain bounded while accepted scenes are superseded.
 for i in range(2,7):
  p.cmd('viewer-scene-submit',json.dumps(scene(i,'FF0000' if i%2 else '0000FF')))
  presented(i)
 assert p.cmd('viewer-scene-status')['gpu_frames']<=3
 # Resize A->B->A cannot validate an old scene with the same numeric dimensions.
 p.cmd('set_property','geometry','900x650')
 p.wait(lambda:p.cmd('viewer-scene-status')['width']==900)
 middle=p.cmd('viewer-scene-status');assert middle['presented']==0
 rejected(first)
 p.cmd('set_property','geometry','800x600')
 p.wait(lambda:p.cmd('viewer-scene-status')['width']==800)
 assert p.cmd('viewer-scene-status')['window_epoch']>middle['window_epoch']
 rejected(first)
 p.cmd('viewer-scene-submit',json.dumps(scene(7)));presented(7)
 # Every load gets a new native identity, even when the same path is reused.
 old=p.cmd('viewer-scene-status')['content_epoch']
 p.cmd('loadfile',str(source))
 p.wait(lambda:p.cmd('viewer-scene-status')['content_epoch']>old)
 p.wait(lambda:p.prop('video-out-params'))
 rejected(first)
 p.cmd('viewer-scene-submit',json.dumps(scene(8)));presented(8)
 final=p.cmd('viewer-scene-status')
 (out/'report.json').write_text(json.dumps(dict(red=red,white=white,final=final),indent=2))
 print('PASS native queued/accepted/submitted, ASS+BGRA pixels, bounded resources, resize ABA, load identity')
