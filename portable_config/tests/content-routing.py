"""Renamed bytes must retain decoding route, media kind, format and cover pixels."""
import json
from pathlib import Path
import runpy
import shutil
import struct
import subprocess
import tempfile
import time

import numpy as np
from PIL import Image
from player_session import Player, ROOT

out = ROOT/'portable_config/cache/runtime/content-routing'
out.mkdir(parents=True, exist_ok=True)
ffmpeg = ROOT/'portable_config/windows/ffmpeg/bin/ffmpeg.exe'
worker = ROOT/'portable_config/windows/cover-worker.exe'
report = []

with tempfile.TemporaryDirectory(prefix='mpv-content-routing-') as directory:
    folder = Path(directory)
    im = Image.new('RGB', (320, 240), (43, 124, 207))
    im.save(folder/'original.png');im.save(folder/'original.tif', compression='raw')
    import OpenEXR, Imath
    header=OpenEXR.Header(320,240)
    header['channels']={c:Imath.Channel(Imath.PixelType(Imath.PixelType.HALF)) for c in 'RGB'}
    exr=OpenEXR.OutputFile(str(folder/'original.exr'),header)
    exr.writePixels({c:np.full((240,320),.25,dtype=np.float16).tobytes() for c in 'RGB'});exr.close()
    pixels = im.tobytes()
    for version, ext in ((1, 'psd'), (2, 'psb')):
        (folder/('original.'+ext)).write_bytes(b'8BPS'+struct.pack('>H', version)+bytes(6)
            +struct.pack('>HIIHH', 3, 240, 320, 8, 3)+bytes(8)
            +bytes(4 if version==1 else 8)+bytes(2)+b''.join(pixels[c::3] for c in range(3)))
    subprocess.run([str(ffmpeg), '-v', 'error', '-y', '-f', 'lavfi', '-i',
        'color=c=blue:s=320x240:d=3:r=5', '-f', 'lavfi', '-i', 'sine=d=3',
        '-c:v', 'libx264', '-c:a', 'aac', str(folder/'movie.mp4')], check=True)
    subprocess.run([str(ffmpeg), '-v', 'error', '-y', '-f', 'lavfi', '-i', 'sine=d=3',
        '-i', str(folder/'original.png'), '-map', '0:a', '-map', '1:v', '-c:a', 'libmp3lame',
        '-c:v', 'copy', '-disposition:v', 'attached_pic', str(folder/'song.mp3')], check=True)
    pack = runpy.run_path(str(ROOT/'portable_config/tests/media-source.py'))['pack']
    pack(folder/'original.ncm', (folder/'song.mp3').read_bytes(), {'musicName': 'Content routing fixture'})
    cases = []
    for ext in ('png', 'psd', 'psb', 'tif', 'exr', 'ncm', 'mp4', 'mp3', 'ts', 'bin'):
        cases.append(('original.png', 'png-as.'+ext, 'image', 'PNG', 'native'))
    cases.append(('original.png','png-without-extension','image','PNG','native'))
    for source, kind, label in (('movie.mp4', 'video', 'MP4 / QuickTime'), ('song.mp3', 'audio', 'MP3')):
        for ext in ('png', 'psd', 'tif', 'exr', 'ncm'):
            cases.append((source, source+'-as.'+ext, kind, label, 'native'))
    for source, label, route in (('original.psd', 'PSD', 'adapter'), ('original.psb', 'PSB', 'adapter'),
                                 ('original.tif', 'TIFF', 'tiles'), ('original.exr', 'EXR', 'tiles'),
                                 ('original.ncm', 'NCM', 'adapter')):
        for ext in ('png', 'mp3'):
            cases.append((source, source+'-as.'+ext, 'audio' if label=='NCM' else 'image', label, route))
    baseline = None
    probe=out/'shell-probe.exe'
    subprocess.run(['g++','-std=c++17','-municode','-O2','-static',
        str(ROOT/'portable_config/tests/shell-media-probe.cpp'),'-o',str(probe),
        '-lole32','-luuid','-lshlwapi','-lshell32','-ladvapi32','-lgdi32'],check=True,capture_output=True)
    with Player(out/'player', isolate_input=True, extra_args=['--mute=yes']) as p:
        for index, (original, name, kind, label, route) in enumerate(cases):
            source = folder/name;shutil.copyfile(folder/original, source)
            begin = time.monotonic();p.cmd('loadfile', str(source))
            metadata = p.wait(lambda: (p.prop('user-data/viewer/metadata') or {}).get('path')==str(source)
                and p.prop('user-data/viewer/metadata'), 12)
            assert p.prop('user-data/viewer/mode')==kind, (name, p.prop('track-list'))
            assert metadata['format']==label, (name, metadata)
            stream = p.prop('user-data/viewer/image-stream') or {}
            input = p.prop('stream-open-filename')
            if route=='native':
                assert input==str(source) and not stream.get('active'), (name, input, stream)
            else:
                assert input.startswith('http://127.0.0.1:'), (name, input)
                assert bool(stream.get('active'))==(route=='tiles'), (name, stream)
            elapsed = (time.monotonic()-begin)*1000
            if original=='original.png':
                p.wait(lambda: p.prop('video-out-params'))
                p.cmd('screenshot-to-file', str(out/'pixels.png'), 'video')
                with Image.open(out/'pixels.png') as frame:
                    actual=np.array(frame.convert('RGB'))[frame.height//2-8:frame.height//2+8,frame.width//2-8:frame.width//2+8]
                if baseline is None:baseline=actual
                assert np.array_equal(actual,baseline), name
            result = subprocess.run([str(worker), '--icon', str(source)], capture_output=True, timeout=35)
            assert result.returncode==0, (name,result.stderr)
            icon = Path(result.stdout.decode())
            assert icon.with_suffix('.kind').read_bytes().decode('utf-16-le')==kind, name
            if original=='original.png':
                with Image.open(icon.with_suffix('.png')) as preview:
                    assert preview.convert('RGB').getpixel((preview.width//2,preview.height//2))==(43,124,207), name
            if name=='png-as.psd':
                shell=subprocess.run([str(probe),str(source),str(out/'renamed-psd'),'thumbnail-only'],capture_output=True,timeout=15)
                assert shell.returncode==0,shell.stdout
                with Image.open(out/'renamed-psd-thumbnail.bmp') as preview:
                    assert preview.convert('RGB').getpixel((preview.width//2,preview.height//2))==(43,124,207)
            if name=='movie.mp4-as.png':
                health=p.wait(lambda: (p.prop('user-data/viewer/decode-health') or {}).get('status')=='complete'
                    and p.prop('user-data/viewer/decode-health'),15)
                assert health['input'].startswith('http://127.0.0.1:'),health
                p.cmd('script-message-to','viewer_ui','toggle-info')
                spectrum=p.wait(lambda: (p.prop('user-data/viewer/video-spectrum-status') or {}).get('ready',0)>0
                    and p.prop('user-data/viewer/video-spectrum-status'),15)
                assert spectrum['errors']==0,spectrum
            if name=='song.mp3-as.png':
                p.cmd('set_property','user-data/viewer/debug-info',True)
                p.wait(lambda: (p.prop('user-data/viewer/audio-layout') or {}).get('cover'),15)
                p.cmd('script-message-to','viewer_audio','toggle-info')
                p.wait(lambda: ((p.prop('user-data/viewer/audio-layout') or {}).get('spectrum_window') or {}).get('ready',0)>0,15)
                assert p.prop('user-data/viewer/audio-layout')['spectrum_window']['errors']==0
            report.append(dict(name=name,mode=kind,format=label,route=route,load_ms=round(elapsed,2)))
            print('PASS',name,kind,label,route,round(elapsed),flush=True)
    # Content validation must still reject source code/random bytes, even with
    # image/audio/video suffixes. Truncated signatures never count as decoding.
    for name, data in [('code.ts', b'export const value: number = 42;'),
                       ('code.psd', b'export const value = 42;'),
                       ('broken.png', b'\x89PNG\r\n\x1a\n'),
                       ('broken.ncm', b'CTENFDAM\0\0')]:
        source=folder/name;source.write_bytes(data)
        result=subprocess.run([str(worker),'--icon',str(source)],capture_output=True,timeout=35)
        assert result.returncode!=0,(name,result.stdout)
        print('PASS rejected',name,flush=True)
    assert 'Lua error' not in (out/'player/player.log').read_text(encoding='utf-8',errors='replace')
(out/'report.json').write_text(json.dumps(report,ensure_ascii=False,indent=2),encoding='utf-8')
print('PASS renamed image/video/audio playback, actual format, native route, image pixels and content-validated covers')
