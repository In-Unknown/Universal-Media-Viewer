"""Verify console glyphs and underlying album artwork on the presented audio frame."""
import argparse
import json
import subprocess
import time
from pathlib import Path

import numpy as np
from PIL import Image
from player_session import Player, ROOT
from window_capture import window, capture_client


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--installed', type=Path)
    args = parser.parse_args()
    out = ROOT / 'portable_config/cache/runtime/console-cover'
    out.mkdir(parents=True, exist_ok=True)
    art, song = out/'magenta.png', out/'sample.mp3'
    Image.new('RGB', (300, 300), (230, 38, 210)).save(art)
    subprocess.run(['ffmpeg','-loglevel','error','-y','-f','lavfi','-i','sine=duration=18',
                    '-i',str(art),'-map','0:a','-map','1:v','-c:v','copy',
                    '-disposition:v','attached_pic',str(song)], check=True)
    options = ['--config-dir='+str(args.installed.parent/'portable_config')] if args.installed else []
    with Player(out, geometry='1100x800+40+40', executable=args.installed, extra_args=options+[str(song)]) as p:
        layout = p.wait(lambda: (a if (a:=p.prop('user-data/viewer/audio-layout')) and a.get('cover') else None))
        hwnd = p.wait(lambda: window(p.proc.pid))
        record = layout['record']
        radius = int(record['radius']*.42)
        x, y = round(record['x']), round(record['y'])
        def sample():
            return np.asarray(capture_client(hwnd))[y-radius:y+radius,x-radius:x+radius,:3].astype(int)
        def artwork(frame):
            r,g,b = frame.transpose(2,0,1)
            return (r>g+35) & (b>g+35)
        def glyphs(frame):
            r,g,b = frame.transpose(2,0,1)
            return (g>150) & (g>r+70) & (g>b+70)
        p.wait(lambda: artwork(sample()).mean()>.9)
        p.cmd('keypress','/')
        p.wait(lambda: p.prop('user-data/mpv/console/open'))
        logs = [dict(text='MMMM '*60,style=r'{\1c&H00FF00&\bord0\shad0}') for _ in range(30)]
        p.cmd('script-message-to','console','set-log','commands>',json.dumps(logs))
        time.sleep(.45)
        frame = sample()
        green, magenta = int(glyphs(frame).sum()), int(artwork(frame).sum())
        print(f'Inside artwork: {green} console glyph pixels, {magenta} artwork pixels',flush=True)
        assert green>100 and magenta>100
        p.cmd('keypress','ESC')
        p.wait(lambda: not p.prop('user-data/mpv/console/open'))
        p.wait(lambda: not glyphs(sample()).any() and artwork(sample()).mean()>.9)
        print('PASS console closes cleanly and artwork remains visible')


if __name__=='__main__':
    main()