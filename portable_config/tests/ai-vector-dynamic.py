"""Synthetic Illustrator-compatible PDF: vector detail at large zoom."""
import pathlib
import tempfile
import time
import sys

import numpy as np

sys.path.insert(0, str(pathlib.Path(__file__).parent))
from player_session import Player
from window_capture import window, capture_client
from PIL import Image


def sample(path):
    objects = [
        b'<< /Type /Catalog /Pages 2 0 R >>',
        b'<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
        b'<< /Type /Page /Parent 2 0 R /MediaBox [0 0 500 500] /Resources << >> /Contents 4 0 R >>',
    ]
    stream = b'1 1 1 rg 0 0 500 500 re f 0 0 0 rg 250 0 .05 500 re f'
    objects.append(b'<< /Length ' + str(len(stream)).encode() + b' >>\nstream\n' + stream + b'\nendstream')
    data = b'%PDF-1.4\n'
    offsets = [0]
    for index, obj in enumerate(objects, 1):
        offsets.append(len(data))
        data += str(index).encode() + b' 0 obj\n' + obj + b'\nendobj\n'
    xref = len(data)
    data += b'xref\n0 5\n0000000000 65535 f \n'
    data += b''.join(f'{offset:010d} 00000 n \n'.encode() for offset in offsets[1:])
    data += f'trailer\n<< /Size 5 /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF'.encode()
    path.write_bytes(data)


with tempfile.TemporaryDirectory(prefix='mpv-ai-vector-') as temporary:
    root = pathlib.Path(temporary)
    source = root / 'stripe.ai'
    sample(source)
    neighbor = root / 'next.png'
    Image.new('RGB', (1000, 1000), (20, 180, 80)).save(neighbor)
    playlist = root / 'list.m3u'
    playlist.write_text(str(source) + '\n' + str(neighbor), encoding='utf-8')
    with Player(root / 'player', isolate_input=True, geometry='800x800+20+20',
                extra_args=['--target-trc=srgb', str(playlist)]) as player:
        player.wait(lambda: (player.prop('user-data/viewer/image-stream-status') or {}).get('phase') == 'viewport', 30)
        info = player.prop('user-data/viewer/image-stream')
        assert info['vector'] and abs(info['logical_width'] - 1000) < 1
        assert info['display_unit'] == 'pt' and abs(info['display_width'] - 500) < 1
        player.wait(lambda: (player.prop('user-data/viewer/metadata') or {}).get('dimensions') == '500 x 500 pt')
        hwnd = player.wait(lambda: window(player.proc.pid))
        time.sleep(.2)
        dimensions = player.prop('osd-dimensions')
        width = dimensions['w']
        top = round(dimensions['h'] * player.prop('video-margin-ratio-top'))
        height = dimensions['h'] - top - round(dimensions['h'] * player.prop('video-margin-ratio-bottom'))
        options = player.prop('glsl-shader-opts')
        prefix = info['shader_prefix'] + '/'
        for serial, scale in enumerate((128, 512), 100):
            span_x = 1000 * scale / width
            span_y = 1000 * scale / height
            options.update({prefix + key: str(value) for key, value in {
                'center_x': .5, 'center_y': .5, 'span_x': span_x, 'span_y': span_y,
            }.items()})
            player.cmd('set_property', 'glsl-shader-opts', options)
            pathlib.Path(info['request']).write_text(f'{serial} .5 .5 {span_x} {span_y} {width} {height}')
            started = time.monotonic()
            good = False
            while time.monotonic() - started < 15:
                frame = np.asarray(capture_client(hwnd))
                line = frame[top + height // 2, :, :3]
                center = width // 2
                stripe_width = round(.1 * scale)
                left = line[center - 12:center - 4]
                black = line[center + 2:center + stripe_width - 2]
                right = line[center + stripe_width + 4:center + stripe_width + 12]
                good = left.min() > 240 and black.max() < 25 and right.min() > 240
                if good:
                    break
                time.sleep(.04)
            if not good:
                raise AssertionError((scale, line[center - 20:center + 60, 0].tolist(),
                                      player.prop('user-data/viewer/image-stream-status')))
            print(f'AI vector zoom {scale}x: crisp in {round((time.monotonic()-started)*1000)} ms')
        initial = np.asarray(capture_client(hwnd))[:, :, :3].copy()
        player.cmd('playlist-next', 'force')
        player.wait(lambda: (player.prop('user-data/viewer/metadata') or {}).get('path') == str(neighbor), 20)
        player.cmd('playlist-prev', 'force')
        player.wait(lambda: (player.prop('user-data/viewer/image-stream-status') or {}).get('phase') == 'viewport', 20)
        player.wait(lambda: (player.prop('user-data/viewer/metadata') or {}).get('path') == str(source), 20)
        # Returning from a native image must not reinterpret its RGB frame as
        # the AI tile transport or preserve stale GPU page/slot identities.
        interior = (slice(top + 25, top + height - 25), slice(25, width - 25))
        player.cmd('set_property', 'glsl-shader-opts', options)
        pathlib.Path(info['request']).write_text(f'103 .5 .5 {span_x} {span_y} {width} {height}')
        def matches():
            revisited = np.asarray(capture_client(hwnd))[:, :, :3]
            if revisited.shape != initial.shape:
                return False
            return np.abs(revisited[interior].astype(int) - initial[interior].astype(int)).max() <= 3
        player.wait(matches, 15)
        print('AI native-neighbor revisit: same viewport pixels')
