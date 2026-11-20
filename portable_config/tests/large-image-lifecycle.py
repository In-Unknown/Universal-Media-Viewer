"""Large TIFF content, coherent fallback, failed-load and switching regression."""
import argparse
import json
import os
import time
from pathlib import Path

import numpy as np
import psutil
from PIL import Image

from player_session import Player

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--output', type=Path, required=True)
parser.add_argument('--directory-source', type=Path, help='Also test real directory next/previous')
args = parser.parse_args()
out = args.output.resolve()
out.mkdir(parents=True, exist_ok=True)
# Three distant regions are unambiguously different, even in a coarse preview.
pixels = np.zeros((17001, 128, 3), dtype=np.uint8)
pixels[:5667] = (200, 30, 20)
pixels[5667:11334] = (20, 190, 35)
pixels[11334:] = (25, 40, 210)
pixels[:, ::2] //= 2
image = out / 'layerless.tif'
Image.fromarray(pixels).save(image)
ordinary = out / 'ordinary.png'
Image.new('RGB', (320, 200), (70, 150, 100)).save(ordinary)
gray = out / 'gray.tif'
Image.new('L', (320, 200), 120).save(gray)
bad = out / 'broken.exr'
bad.write_bytes(b'\x76\x2f\x31\x01truncated EXR header')
playlist = out / 'failure.m3u'
playlist.write_text(str(bad) + '\n' + str(ordinary) + '\n', encoding='utf-8')

with Player(out / 'player', isolate_input=True, geometry='800x800+6000+0', extra_args=[
        '--msg-level=all=warn', '--gpu-api=opengl', '--target-trc=srgb',
        '--target-prim=bt.709', '--target-peak=203', '--icc-profile-auto=no', str(image)]) as p:
    state = p.wait(lambda: (p.prop('user-data/viewer/image-stream-status') or {}).get('phase') == 'viewport', 30)
    info = p.prop('user-data/viewer/image-stream')
    workers = [c for c in psutil.Process(p.proc.pid).children() if c.name() == 'viewer-image-worker-v4.exe']
    assert len(workers) == 1
    assert p.prop('user-data/viewer/metadata')['dimensions'] == '128 x 17001'
    p.cmd('script-message-to','viewer_ui','actual-size')
    time.sleep(.2)
    pose=p.prop('glsl-shader-opts')
    assert abs(float(pose[info['shader_prefix']+'/span_x'])*p.prop('osd-dimensions')['w']-128)<.001
    print('Original-size action maps one source pixel to one display pixel', flush=True)
    # Exercise the production animation/request publisher, not direct shader
    # requests only. The last wheel position must eventually receive real detail.
    for _ in range(20):
        p.cmd('script-message-to','viewer_ui','zoom-center','.08')
        time.sleep(.03)
    time.sleep(.5)
    serial=int(Path(info['request']).read_text().split()[0])
    p.wait(lambda:(p.prop('user-data/viewer/image-stream-status') or {}).get('id')==serial,20)
    assert p.prop('user-data/viewer/image-stream-status')['source_step']==1
    p.cmd('script-message-to','viewer_ui','actual-size')
    print('Continuous zoom settles to the latest original-pixel region',flush=True)
    time.sleep(2.4)
    d = p.prop('osd-dimensions')
    top = round(d['h'] * p.prop('video-margin-ratio-top'))
    bottom = round(d['h'] * p.prop('video-margin-ratio-bottom'))
    cw, ch = d['w'], d['h'] - top - bottom
    # Move the GPU camera first, deliberately withholding the new region request.
    # Old detail tiles must not follow the camera and cover the new source region.
    opts = p.prop('glsl-shader-opts')
    for key, value in dict(center_x=.5, center_y=(8500.5-14500)/ch, span_x=128/cw, span_y=17001/ch).items():
        opts[info['shader_prefix']+'/'+key] = str(value)
    p.cmd('set_property', 'glsl-shader-opts', opts)
    time.sleep(.15)
    p.cmd('screenshot-to-file', str(out/'fallback.png'), 'window')
    frame = np.asarray(Image.open(out/'fallback.png'))
    center = frame[top+ch//2, cw//2, :3]
    assert center[2] > center[0]*3 and center[2] > center[1]*2, center
    assert np.all(frame[top+ch//2, 10, :3] == 32), 'Canvas must use native SDR #202020'
    print('Stale detail stays in source coordinates; blue fallback and #202020 canvas passed', flush=True)
    # Fully resident sources keep accepting camera requests while paused,
    # without uploading replacement frames. This is not a backpressure test.
    initial_bytes=p.prop('user-data/viewer/image-stream-status')['upload_bytes']
    p.cmd('set_property','pause',True)
    request=Path(info['request']);pending=request.with_suffix('.pause')
    for serial in range(20000,20030):
        pending.write_text(f'{serial} .5 .5 {128/cw} {17001/ch} {cw} {ch}')
        pending.replace(request)
        time.sleep(.22)
    assert workers[0].is_running()
    p.cmd('set_property','pause',False)
    p.wait(lambda:(p.prop('user-data/viewer/image-stream-status') or {}).get('id')==20029,20)
    assert p.prop('user-data/viewer/image-stream-status')['source_step']==1
    assert p.prop('user-data/viewer/image-stream-status')['upload_bytes']==initial_bytes
    print('Long pause accepts the latest camera with zero additional uploads',flush=True)
    # Return to ordinary media; source filters, camera and worker must all detach.
    p.cmd('loadfile', str(ordinary))
    p.wait(lambda: p.prop('path') == str(ordinary) and p.prop('video-out-params').get('w') == 320)
    p.wait(lambda: not workers[0].is_running(), 8)
    assert not p.prop('user-data/viewer/image-stream')
    assert all(f.get('label') != 'viewer-image-stream' for f in p.prop('vf'))
    assert not any(info['shader'] == s for s in p.prop('glsl-shaders'))
    assert p.prop('keepaspect') is True,'Packet geometry leaked into ordinary images'
    print('Ordinary-image transition and helper cleanup passed', flush=True)
    p.cmd('loadfile',str(gray))
    p.wait(lambda:p.prop('path')==str(gray) and p.prop('video-out-params').get('w')==320 and
           (p.prop('user-data/viewer/metadata') or {}).get('path')==str(gray))
    assert not p.prop('user-data/viewer/image-stream'),'Small unsupported TIFF layout must retain native decoding'
    assert p.prop('keepaspect') is True
    print('Small grayscale TIFF native fallback passed',flush=True)
    # Existing playlist contains a next image. A failed source must stay selected.
    p.cmd('loadlist', str(playlist), 'replace')
    p.wait(lambda: (p.prop('user-data/viewer/image-stream') or {}).get('failed'), 10)
    time.sleep(2.6)
    assert (p.prop('user-data/viewer/toast') or {}).get('active'),'Error must remain visible'
    assert p.prop('path') == str(bad), p.prop('path')
    assert p.prop('playlist-pos') == 0
    assert p.prop('video-out-params')['w'] == 2
    p.cmd('playlist-next', 'force')
    p.wait(lambda: p.prop('path') == str(ordinary) and p.prop('video-out-params')['w'] == 320)
    print('Failed EXR did not auto-advance; explicit next still works', flush=True)
    # Cancel while a fresh helper is starting, then reopen repeatedly.
    for _ in range(3):
        p.cmd('loadfile', str(image))
        time.sleep(.03)
        p.cmd('loadfile', str(ordinary))
        p.wait(lambda: p.prop('path') == str(ordinary) and not p.prop('user-data/viewer/image-stream'))
    time.sleep(.3)
    assert not any(c.name() == 'viewer-image-worker-v4.exe' for c in psutil.Process(p.proc.pid).children())
    print('Rapid cancellation: no stale state or orphan workers', flush=True)

if args.directory_source:
    first=args.directory_source.resolve()
    with Player(out/'directory',isolate_input=True,extra_args=['--autocreate-playlist=same',str(first)]) as p:
        p.wait(lambda:(p.prop('user-data/viewer/metadata') or {}).get('path')==str(first),30)
        items=p.prop('playlist');assert len(items)>=2,items
        index=p.prop('playlist-pos');peer=index+1 if index+1<len(items) else index-1
        peerpath=items[peer]['filename']
        p.cmd('script-message-to','viewer_playback','adjacent',str(peer-index))
        p.wait(lambda:(p.prop('user-data/viewer/metadata') or {}).get('path')==peerpath and
               (p.prop('user-data/viewer/image-position') or {}).get('index')==peer+1,60)
        print('Directory peer loaded',Path(peerpath).name.encode('ascii','backslashreplace').decode(),p.prop('user-data/viewer/metadata')['dimensions'],flush=True)
        p.cmd('script-message-to','viewer_playback','adjacent',str(index-peer))
        p.wait(lambda:(p.prop('user-data/viewer/metadata') or {}).get('path')==str(first) and
               (p.prop('user-data/viewer/image-position') or {}).get('index')==index+1,60)
        assert p.prop('user-data/viewer/image-position')['total']==len(items)
        print('Directory navigation and correct counters passed',flush=True)
