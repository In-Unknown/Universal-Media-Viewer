"""Audit actual GPU residency and moving window pixels (no mpv screenshot redraw).

The source fixture has known colors and single-pixel detail across every tile.
Changing only camera uniforms deliberately withholds worker requests: a resident
image must remain sharp without decoder work, even while transport is paused.
"""
import argparse,json,time
from pathlib import Path
import numpy as np
from PIL import Image
from player_session import Player
from window_capture import capture_client as capture,window,u

parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--output',type=Path,required=True)
parser.add_argument('--gpu-api',default='d3d11',choices=['d3d11','opengl'])
parser.add_argument('--minimize-upload',action='store_true')
args=parser.parse_args();out=args.output.resolve();out.mkdir(parents=True,exist_ok=True)
w,h=790,18901
x=np.arange(w,dtype=np.uint32)[None,:];y=np.arange(h,dtype=np.uint32)[:,None]
pixels=np.empty((h,w,3),dtype=np.uint8)
pixels[:,:,0]=25+(x*17+y*3)%201
pixels[:,:,1]=25+(x*7+y*11)%201
pixels[:,:,2]=25+(x*5+y*23)%201
source=out/'pattern.tif';Image.fromarray(pixels).save(source)
linear=pixels.astype(np.float32)/255
linear=np.where(linear<=.04045,linear/12.92,((linear+.055)/1.055)**2.4)
mips=[linear]
for _ in range(4):
    a=mips[-1];a=np.pad(a,((0,a.shape[0]%2),(0,a.shape[1]%2),(0,0)),mode='edge')
    mips.append((a[::2,::2]+a[1::2,::2]+a[::2,1::2]+a[1::2,1::2])*.25)
def filtered(xx,yy,scale):
    lod=np.log2(1/scale);level=int(lod)
    def sample(l):
        a=mips[l];px=xx/2**l-.5;py=yy/2**l-.5
        ix=np.floor(px).astype(int);iy=np.floor(py).astype(int)
        fx=(px-ix)[...,None];fy=(py-iy)[...,None]
        return (a[iy,ix]*(1-fx)+a[iy,ix+1]*fx)*(1-fy)+(a[iy+1,ix]*(1-fx)+a[iy+1,ix+1]*fx)*fy
    v=sample(level)*(1-(lod-level))+sample(level+1)*(lod-level)
    return np.rint(np.where(v<=.0031308,v*12.92,1.055*v**(1/2.4)-.055)*255).astype(int)
report={'api':args.gpu_api,'size':[w,h],'samples':[]}
with Player(out/'player',isolate_input=True,geometry='800x800+20+20',extra_args=[
        '--gpu-api='+args.gpu_api,'--target-trc=srgb',str(source)]) as p:
    if args.minimize_upload:
        p.wait(lambda:(p.prop('user-data/viewer/image-stream') or {}).get('active'),30)
        hwnd=p.wait(lambda:window(p.proc.pid));u.ShowWindow(hwnd,6);time.sleep(.8);u.ShowWindow(hwnd,9)
    p.wait(lambda:(p.prop('user-data/viewer/image-stream-status') or {}).get('phase')=='viewport',30)
    info=p.prop('user-data/viewer/image-stream');assert info['resident']
    hwnd=p.wait(lambda:window(p.proc.pid));time.sleep(.3)
    d=p.prop('osd-dimensions');cw=d['w'];top=round(d['h']*p.prop('video-margin-ratio-top'))
    ch=d['h']-top-round(d['h']*p.prop('video-margin-ratio-bottom'))
    opts=p.prop('glsl-shader-opts');prefix=info['shader_prefix']+'/'
    opts[prefix+'audit_pages']='1';p.cmd('set_property','glsl-shader-opts',opts)
    begin=time.perf_counter()
    while True:
        frame=np.asarray(capture(hwnd));line=frame[top+ch//2,:,:3]
        if np.all((line[:,1]>245)&(line[:,0]<3)):break
        if time.perf_counter()-begin>=8:
            Image.fromarray(frame).save(out/'missing-pages.png')
            bad=np.flatnonzero(~((line[:,1]>245)&(line[:,0]<3)))
            raise AssertionError(('GPU did not receive all source/mip pages',bad.tolist(),line[bad].tolist()))
        time.sleep(.01)
    report['gpu_complete_after_status_ms']=(time.perf_counter()-begin)*1000
    report['info']=info
    state=p.prop('user-data/viewer/image-stream-status');before=state['upload_bytes']
    report['initial_upload_bytes']=before
    opts[prefix+'audit_pages']='0';p.cmd('set_property','pause',True)
    # No request-file changes: all of these poses must be served entirely by GPU.
    for i in range(44):
        scale=[1,2,4,16,128][i%5] if i<40 else [.5,.25,.125,.75][i-40]
        ox=(i*41)%600 if scale>=1 else 0;oy=(i*431)%(h-800)
        opts.update({prefix+k:str(v) for k,v in dict(center_x=(w/2-ox)*scale/cw,
            center_y=(h/2-oy)*scale/ch,span_x=w*scale/cw,span_y=h*scale/ch).items()})
        start=time.perf_counter();p.cmd('set_property','glsl-shader-opts',opts)
        # At 12800%, each source texel occupies a 128x128 block.
        yy,xx=np.mgrid[0:64,0:64]
        expected=pixels[oy+((yy+16)//scale).astype(int),ox+((xx+16)//scale).astype(int)].astype(int) if scale>=1 else filtered(ox+(xx+16.5)/scale,oy+(yy+16.5)/scale,scale)
        while True:
            frame=np.asarray(capture(hwnd));actual=frame[top+16:top+80,16:80,:3].astype(int)
            error=np.abs(actual-expected)
            if error.max()<=2:break
            assert time.perf_counter()-start<1,(i,float(error.mean()),'moving view did not become exact')
        report['samples'].append({'scale':scale,'ms':(time.perf_counter()-start)*1000,'max_error':int(error.max())})
    # Inspect payloads after transitions, not merely page-table identities. A
    # cropped transport frame used to overwrite pixels without changing IDs.
    report['transitions']=[]
    def check_payloads(name,all_tiles=False):
        time.sleep(.15)
        d=p.prop('osd-dimensions');cw=d['w'];top=round(d['h']*p.prop('video-margin-ratio-top'))
        ch=d['h']-top-round(d['h']*p.prop('video-margin-ratio-bottom'))
        opts=p.prop('glsl-shader-opts');opts[prefix+'audit_pages']='0'
        poses=[(tx*256,min(ty*256,h-64)) for ty in range((h+255)//256) for tx in range((w+255)//256)] if all_tiles else [(0,0),(256,4096),(512,8192),(726,18837)]
        maximum=0
        for ox,oy in poses:
            ox=min(ox,w-64)
            opts.update({prefix+k:str(v) for k,v in dict(center_x=(w/2-ox)/cw,
                center_y=(h/2-oy)/ch,span_x=w/cw,span_y=h/ch).items()})
            p.cmd('set_property','glsl-shader-opts',opts);start=time.perf_counter()
            while True:
                frame=np.asarray(capture(hwnd));actual=frame[top+8:top+56,8:56,:3].astype(int)
                error=np.abs(actual-pixels[oy+8:oy+56,ox+8:ox+56].astype(int))
                if error.max()<=2:break
                if time.perf_counter()-start>2:
                    Image.fromarray(frame).save(out/(name+'-failure.png'))
                    raise AssertionError((name,ox,oy,int(error.max()),float(error.mean())))
            maximum=max(maximum,int(error.max()))
        report['transitions'].append(dict(name=name,regions=len(poses),max_error=maximum))
    for index,(ww,hh) in enumerate([(840,850),(1200,450),(380,950),(800,800)]):
        u.SetWindowPos(hwnd,None,20,20,ww,hh,0x0014)
        check_payloads('resize-'+str(index))
    for key in ['window-maximized','fullscreen']:
        p.cmd('set_property',key,True);check_payloads(key)
        p.cmd('set_property',key,False);check_payloads(key+'-restore')
    u.ShowWindow(hwnd,6);time.sleep(.15);u.ShowWindow(hwnd,9)
    check_payloads('minimize-restore',all_tiles=True)
    opts=p.prop('glsl-shader-opts');opts[prefix+'audit_pages']='1';p.cmd('set_property','glsl-shader-opts',opts)
    time.sleep(.15);frame=np.asarray(capture(hwnd));line=frame[frame.shape[0]//2,:,:3]
    assert np.all((line[:,1]>245)&(line[:,0]<3)),'Resize lost source pages'
    after=p.prop('user-data/viewer/image-stream-status')['upload_bytes']
    assert after==before,(before,after)
    report['interaction_upload_bytes']=after-before
latencies=[s['ms'] for s in report['samples']]
report['latency_ms']={'p50':float(np.median(latencies)),'p95':float(np.quantile(latencies,.95)),'max':max(latencies)}
(out/'report.json').write_text(json.dumps(report,indent=2),encoding='utf-8')
print(json.dumps({'latency_ms':report['latency_ms'],'interaction_upload_bytes':report['interaction_upload_bytes']}),flush=True)
