"""Check decoded evidence and its actual rendered pixels on the seek track."""
import json, time
from PIL import Image, ImageChops
from player_session import Player, ROOT

out = ROOT / 'portable_config/cache/decode-health-overlay'
media = ROOT / 'portable_config/cache/decode-health-test/damaged.ts'
assert media.exists(), 'Run decode-health.py first'
with Player(out) as p:
    p.cmd('loadfile', str(media))
    p.wait(lambda: (p.prop('user-data/viewer/decode-health') or {}).get('status') == 'complete')
    health = p.prop('user-data/viewer/decode-health')
    assert health['source'] == str(media) and health['errors'] > 0 and health['runs'], health
    p.cmd('set_property', 'pause', True)
    p.cmd('script-message-to', 'modernz', 'osc-visibility', 'always', 'yes')
    p.cmd('mouse', 10, 10)
    time.sleep(2.6)
    p.cmd('screenshot-to-file', str(out / 'marked.png'), 'window')
    bar = p.prop('user-data/viewer/control-bounds')['seekbar']
    p.cmd('set_property', 'user-data/viewer/decode-health', dict(health, runs=[]))
    # A paused video also needs a normal OSC invalidation after changing the evidence.
    p.cmd('script-message-to', 'modernz', 'osc-show')
    time.sleep(.25)
    p.cmd('screenshot-to-file', str(out / 'plain.png'), 'window')
    marked = Image.open(out / 'marked.png').convert('RGB')
    plain = Image.open(out / 'plain.png').convert('RGB')
    # Hover feedback legitimately changes its health text above the track.
    # Ignore one-level GPU rounding and compare the track plus everything below it.
    top = int(bar['y1']) - 2
    diff = ImageChops.difference(marked, plain).crop((0, top, marked.width, marked.height))
    box = diff.point(lambda v: 255 if v > 8 else 0).getbbox()
    box = (box[0], box[1]+top, box[2], box[3]+top) if box else None
    assert box and box[1] >= bar['y1'] - 2 and box[3] <= bar['y2'] + 2, (box, bar)
    assert box[0] >= bar['x1'] - 2 and box[2] <= bar['x2'] + 2, (box, bar)
    assert abs((box[1]+box[3])/2-(bar['y1']+bar['y2'])/2)<2, (box, bar)
    report = {'error_events': health['errors'], 'frames': health['frames'], 'colored_pixels_bounds': box, 'seekbar_bounds': bar}
    (out / 'report.json').write_text(json.dumps(report, indent=2), encoding='utf-8')
    # The first scan's cache must reproduce the same intervals after a file change.
    p.cmd('loadfile', str(media.with_name('healthy.ts')))
    p.wait(lambda: (p.prop('user-data/viewer/decode-health') or {}).get('source') == str(media.with_name('healthy.ts')))
    p.cmd('loadfile', str(media))
    p.wait(lambda: ((p.prop('user-data/viewer/decode-health') or {}).get('source') == str(media) and
                   (p.prop('user-data/viewer/decode-health') or {}).get('status') == 'complete'))
    assert p.prop('user-data/viewer/decode-health')['runs'] == health['runs']
print(json.dumps(report, indent=2))
