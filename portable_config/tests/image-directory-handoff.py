"""Exercise real adjacent actions across native and tiled TIFF decoders."""
import argparse,json,time
from pathlib import Path
import numpy as np
from PIL import Image
from player_session import Player
from window_capture import window,capture_client,u
from large_image_reference import source_pixels

parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--source',type=Path,required=True)
parser.add_argument('--output',type=Path,required=True)
parser.add_argument('--repeat',type=int,default=12)
parser.add_argument('--window-width',type=int,default=0)
parser.add_argument('--baseline-frame',type=Path,help='Confirm a saved pre-fix transition is still rejected')
args=parser.parse_args();out=args.output.resolve();out.mkdir(parents=True,exist_ok=True)
rows=[]
with Player(out/'player',isolate_input=True,extra_args=['--autocreate-playlist=same',str(args.source)]) as p:
    p.cmd('set_property','user-data/viewer/debug-info',True)
    p.wait(lambda:(p.prop('user-data/viewer/image-stream-status') or {}).get('phase')=='viewport',30)
    hwnd=window(p.proc.pid);items=p.prop('playlist');assert len(items)==2,items
    time.sleep(.4)
    if args.window_width:
        u.SetWindowPos(hwnd,None,20,20,args.window_width,1572,0x0014);time.sleep(.3)
    canvas_width=p.prop('user-data/viewer/image-view')['width']
    expected_patches=[]
    # During upload, valid lower mip levels may precede original detail. Build
    # independent linear-light references, so a real preview is distinguishable
    # from a squeezed full image or a raw transport atlas (not a loose tolerance).
    preview_patches=[]
    for item in items:
        from PIL import Image as SourceImage
        with SourceImage.open(item['filename']) as src:sw,sh=src.size
        original=source_pixels(Path(item['filename']),0,0,sw,sh)
        yy,xx=np.mgrid[256:384,128:320]
        yy=np.floor((yy+.5)*sw/canvas_width).astype(int);xx=np.floor((xx+.5)*sw/canvas_width).astype(int)
        expected_patches.append(original[yy,xx].astype(int))
        a=original.astype(np.float32)/255
        a=np.where(a<=.04045,a/12.92,((a+.055)/1.055)**2.4)
        level=0
        while a.shape[:2]!=(1,1):
            a=np.pad(a,((0,a.shape[0]%2),(0,a.shape[1]%2),(0,0)),mode='edge')
            a=(a[::2,::2]+a[1::2,::2]+a[::2,1::2]+a[1::2,1::2])*.25;level+=1
            v=a[yy//2**level,xx//2**level]
            preview_patches.append(np.rint(np.where(v<=.0031308,v*12.92,1.055*v**(1/2.4)-.055)*255).astype(int))
    top=round(p.prop('user-data/viewer/image-view')['top'])
    if args.baseline_frame:
        before=np.asarray(Image.open(args.baseline_frame))[top+256:top+384,128:320,:3].astype(int)
        wrong=np.minimum.reduce([np.max(np.abs(before-ref),axis=2) for ref in expected_patches+preview_patches])
        assert wrong.max()>2,'Reference model incorrectly accepted the old corrupted frame'
        print('Pre-fix frame rejected, maximum distance from every valid reference:',int(wrong.max()),flush=True)
    transitions=[]
    for i in range(args.repeat):
        index=p.prop('playlist-pos');target=1-index;path=Path(items[target]['filename'])
        p.cmd('script-message-to','viewer_playback','adjacent',str(target-index))
        started=time.monotonic();deadline=started+10;frames=0;bad=[]
        while time.monotonic()<deadline:
            shot=capture_client(hwnd);actual=np.asarray(shot)[top+256:top+384,128:320,:3].astype(int)
            errors=[int(np.abs(actual-ref).max()) for ref in expected_patches]
            preview_error=np.minimum.reduce([np.max(np.abs(actual-ref),axis=2) for ref in expected_patches+preview_patches])
            # Empty bootstrap/loading canvas is identifiable; never accept an
            # arbitrary wrong image just because it is temporary.
            gray=np.max(actual)-np.min(actual)<=1 and 25<=actual.mean()<=55
            if preview_error.max()>2 and not gray:
                if not bad:shot.save(out/f'transition-{i}-failure.png')
                bad.append(dict(frame=frames,errors=errors,pose=p.prop('user-data/viewer/image-view'),params=p.prop('video-out-params')))
            frames+=1
            if time.monotonic()-started>=.9:
                info=p.prop('user-data/viewer/image-stream') or {}
                status=p.prop('user-data/viewer/image-stream-status') or {}
                pose=p.prop('user-data/viewer/image-view') or {}
                if info.get('path')==str(path) and status.get('phase')=='viewport' and abs(pose.get('h',0)-canvas_width*info['height']/info['width'])<.01:break
        else:raise AssertionError('New image did not become ready')
        transitions.append(dict(index=i,frames=frames,bad=bad))
        (out/'transitions.json').write_text(json.dumps(transitions,ensure_ascii=False,indent=2),encoding='utf-8')
        state=dict(index=i,path=str(path),params=p.prop('video-out-params'),pose=p.prop('user-data/viewer/image-view'),
                   metadata=p.prop('user-data/viewer/metadata'),opts=p.prop('glsl-shader-opts'),keepaspect=p.prop('keepaspect'))
        rows.append(state);(out/'states.json').write_text(json.dumps(rows,ensure_ascii=False,indent=2),encoding='utf-8')
        shot=capture_client(hwnd);shot.save(out/f'view-{i}.png')
        meta=state['metadata'];pose=state['pose'];w,h=meta['width'],meta['height']
        assert abs(pose['w']/pose['h']-w/h)<1e-6,('Wrong camera aspect',state)
        # At the initial natural-width window these TIFFs must expose their top
        # at 1:1. Independently decode interior source pixels to verify payload.
        assert abs(pose['w']-canvas_width)<.01,(pose,canvas_width)
        top=round(pose['top']);left=round(pose['x']-pose['w']/2)
        expected=expected_patches[target]
        actual=np.asarray(shot)[top+256:top+384,left+128:left+320,:3].astype(int)
        error=np.abs(actual-expected)
        state['max_error']=int(error.max());state['mean_error']=float(error.mean())
        assert error.max()<=2,('Wrong presented source pixels',state)
        assert not bad,('Distorted transition frames',i,len(bad),frames)
        print(i,path.name.encode('ascii','backslashreplace').decode(),state['max_error'],flush=True)
(out/'report.json').write_text(json.dumps(rows,ensure_ascii=False,indent=2),encoding='utf-8')
