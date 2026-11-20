"""Verify persistent GPU storage across decoded frames and camera redraws."""
import os,time
from pathlib import Path
import numpy as np
from PIL import Image
from player_session import Player
out=Path(os.environ['TEMP'])/'viewer-storage-probe';out.mkdir(exist_ok=True)
shader=out/'persistent.glsl'
shader.write_text('''//!TEXTURE CACHE
//!SIZE 16 16
//!FORMAT rgba32f
//!STORAGE

//!HOOK MAIN
//!BIND HOOKED
//!BIND CACHE
//!WIDTH 16
//!HEIGHT 16
//!COMPUTE 8 8
void hook() {
    ivec2 p=ivec2(gl_GlobalInvocationID.xy);
    if(any(greaterThanEqual(p,ivec2(16))))return;
    if(texelFetch(HOOKED_raw,ivec2(0),0).r>.5)
        imageStore(CACHE,p,vec4(1.0,0.0,0.0,1.0));
    memoryBarrierImage();
    imageStore(out_image,p,imageLoad(CACHE,p));
}
''')
data=np.zeros((2,4,16,16),dtype='<f4');data[:,3]=1;data[0,2]=1
(out/'input.raw').write_bytes(data.tobytes())
for api in ('d3d11','opengl'):
    with Player(out/api,isolate_input=True,geometry='320x320+6000+0',extra_args=[
            '--load-scripts=no','--gpu-api='+api,'--demuxer=rawvideo',
            '--demuxer-rawvideo-w=16','--demuxer-rawvideo-h=16',
            '--demuxer-rawvideo-mp-format=gbrapf32','--demuxer-rawvideo-size=4096',
            '--demuxer-rawvideo-fps=1','--keep-open=always',
            '--vf=format=primaries=bt.709:gamma=srgb:colorlevels=full:alpha=premul',
            '--glsl-shaders='+str(shader),str(out/'input.raw')]) as p:
        p.wait(lambda:p.prop('video-out-params'))
        time.sleep(.3)
        for i in range(2):
            p.cmd('screenshot-to-file',str(out/f'{api}-{i}.png'),'video')
            color=np.asarray(Image.open(out/f'{api}-{i}.png'))[8,8,:3]
            assert color[0]>245 and max(color[1:])<3,(api,i,color)
            if i==0:p.cmd('frame-step');time.sleep(.2)
    print(api,'persistent storage survives next input frame',flush=True)
