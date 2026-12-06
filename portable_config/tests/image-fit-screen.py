"""Check both ends of an extreme-aspect image in the actual Windows client area."""
import tempfile
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

from player_session import Player
from window_capture import capture_client, window


def make_strip(path, width, height):
    image = Image.new('RGB', (width, height), (45, 70, 120))
    draw = ImageDraw.Draw(image)
    wide = width > height
    draw.rectangle((0, 0, width // 6 if wide else width, height if wide else height // 6), fill='#ff1005')
    draw.rectangle((5 * width // 6 if wide else 0, 0 if wide else 5 * height // 6, width, height), fill='#0af20f')
    image.save(path)


def shows_expected_ends(player, hwnd, full):
    pixels = np.asarray(capture_client(hwnd), dtype=int)
    h = pixels.shape[0]
    top = round(h * player.prop('video-margin-ratio-top'))
    bottom = round(h * player.prop('video-margin-ratio-bottom'))
    red, green, blue = pixels[top + 2:h - bottom - 2, 2:-2].transpose(2, 0, 1)
    start = ((red > 140) & (red > 2 * green) & (red > 2 * blue)).sum()
    end = ((green > 140) & (green > 2 * red) & (green > 2 * blue)).sum()
    return start > 12 and (end > 12 if full else end == 0)


def main():
    with tempfile.TemporaryDirectory(prefix='umv-long-image-') as temp:
        folder = Path(temp)
        seed = folder / 'seed.png'
        Image.new('RGB', (100, 100), 'gray').save(seed)
        with Player(folder / 'switch', geometry='800x600', isolate_input=True, extra_args=[str(seed)]) as player:
            hwnd = player.wait(lambda: window(player.proc.pid))
            width = player.wait(lambda: player.prop('display-width'))
            height = player.wait(lambda: player.prop('display-height'))
            cases = []
            for axis, screen in [('x', width), ('y', height)]:
                for delta in (-1, 0, 1):
                    length = screen * 9 // 10 + delta
                    size = (length, 100) if axis == 'x' else (100, length)
                    path = folder / f'{axis}-{delta}.png'
                    make_strip(path, *size)
                    cases.append((path, delta <= 0))
            tile = folder / 'tall.tif'
            make_strip(tile, 100, height * 9 // 10)
            for path, full in cases + [(tile, True), cases[-1], cases[1]]:
                player.cmd('loadfile', str(path))
                player.wait(lambda: player.prop('path') == str(path))
                if path == tile:
                    player.wait(lambda: (player.prop('user-data/viewer/image-stream') or {}).get('active'))
                player.wait(lambda: shows_expected_ends(player, hwnd, full))
                print(path.name, 'full' if full else 'anchored', flush=True)
        for index in (1, 5):
            path, full = cases[index]
            with Player(folder / f'open-{index}', geometry='', isolate_input=True, extra_args=[str(path)]) as player:
                hwnd = player.wait(lambda: window(player.proc.pid))
                player.wait(lambda: player.prop('video-out-params'))
                player.wait(lambda: shows_expected_ends(player, hwnd, full))
                print('open', path.name, flush=True)


if __name__ == '__main__':
    main()
