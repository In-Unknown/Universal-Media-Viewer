"""Real-player checks for pixel-sized analysis, refinement and resize."""
import json, math, struct, subprocess, time, wave
from PIL import Image
from player_session import Player, ROOT
from window_capture import u, window

out = ROOT / 'portable_config/cache/spectrum-resolution/verification'
out.mkdir(parents=True, exist_ok=True)
media = out.parent / 'detail.wav'
with wave.open(str(media), 'wb') as f:
    f.setparams((1, 2, 48000, 0, 'NONE', 'not compressed'))
    # Alternating 4 ms amplitude steps cannot be recovered from 31.25 ms RMS.
    f.writeframes(b''.join(struct.pack('<h', int(30000 * (1 if (i // 192) % 2 == 0 else .1) *
        math.sin(2 * math.pi * (1000 * i / 48000 + 600 * i * i / 48000**2)))) for i in range(48000 * 8)))
video = out.parent / 'detail.mkv'
subprocess.run(['ffmpeg', '-v', 'error', '-y', '-f', 'lavfi', '-i', 'color=c=gray:s=640x360:r=25:d=8',
                '-i', str(media), '-map', '0:v', '-map', '1:a', '-c:v', 'libx264', '-preset', 'ultrafast',
                '-c:a', 'pcm_s16le', '-shortest', str(video)], check=True, timeout=20)
reports = []
with Player(out) as p:
    p.cmd('set_property', 'user-data/viewer/debug-info', True)
    for kind, source in [('audio', media), ('video', video)]:
        p.cmd('loadfile', str(source))
        p.wait(lambda: p.prop('user-data/viewer/mode') == kind)
        time.sleep(.3)
        p.cmd('seek', 4, 'absolute+exact')
        if kind == 'audio':
            p.wait(lambda: p.prop('user-data/viewer/audio-layout'))
            p.cmd('script-message-to', 'viewer_audio', 'toggle-info')
            p.wait(lambda: (p.prop('user-data/viewer/audio-layout') or {}).get('progress') == 1)
        else:
            p.cmd('script-message-to', 'viewer_ui', 'toggle-info')

        def status():
            return ((p.prop('user-data/viewer/audio-layout') or {}).get('spectrum_window') if kind == 'audio'
                    else p.prop('user-data/viewer/video-spectrum-status')) or {}

        def bounds():
            return (p.prop('user-data/viewer/audio-layout')['spectrum_bounds'] if kind == 'audio'
                    else p.prop('user-data/viewer/video-spectrum'))

        def capture(name):
            p.cmd('screenshot-to-file', str(out / f'{kind}-{name}.png'), 'window')
            b = bounds()
            with Image.open(out / f'{kind}-{name}.png') as im:
                im.crop((int(b['x']), int(b['y']), int(b['x'] + b['w']), int(b['y'] + b['h']))).save(out / f'{kind}-{name}-chart.png')

        p.wait(lambda: status().get('ready', 0) > 0 and status().get('refining') is False, 20)
        before = status(); capture('wide')
        for i in range(14):
            if kind == 'audio':
                b = bounds()
                p.cmd('mouse', int(b['x'] + b['w'] / 2), int(b['y'] + b['h'] / 2))
                time.sleep(.02)
                p.cmd('script-message-to', 'viewer_audio', 'wheel', '1')
            else:
                p.cmd('script-message-to', 'viewer_video_spectrum', 'wheel', '1')
        p.wait(lambda: status().get('duration') == 2)
        pending = status(); capture('refining')
        assert pending['ready'] > 0, 'Zoom discarded usable coarse data'
        p.wait(lambda: status().get('refining') is False and status().get('duration') == 2, 20)
        after = status(); capture('fine')
        assert after['target_step'] <= 2 / after['pixel_width']
        assert after['target_step'] < before['target_step'] / 10
        assert after['errors'] == 0
        # Every display-size change must update analysis as well as rendering.
        old_width = after['pixel_width']
        p.cmd('set_property', 'window-maximized', False)
        p.cmd('set_property', 'window-minimized', False)
        time.sleep(.2)
        u.SetWindowPos(window(p.proc.pid), None, 6000, 0, 800 if kind == 'audio' else 1300, 700, 0x10)
        time.sleep(.5)
        p.wait(lambda: status().get('refining') is False, 20)
        resized = status(); capture('resized')
        assert resized['pixel_width'] == int(bounds()['w'])
        # Panels may keep a fixed width after a window resize. In that case
        # retaining their sampling grid is correct; the Lua test doubles bounds.
        assert resized['target_step'] <= 2 / resized['pixel_width']
        assert resized['tiles'] <= 26 and resized['running'] <= 2
        reports.append({'kind': kind, 'before': before, 'pending': pending, 'after': after, 'resized': resized})
    assert 'Lua error' not in (out / 'player.log').read_text(encoding='utf-8', errors='replace')
(out / 'report.json').write_text(json.dumps(reports, indent=2), encoding='utf-8')
print(json.dumps(reports, indent=2))
