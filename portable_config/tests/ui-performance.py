"""Numeric, isolated-player startup and fresh-scene cadence measurements.

Uses only synthetic fixtures made by ui-scrolling.py. A visible window is not
proof of a fully presented frame; scene timestamps are not GPU presentation.
No screenshots, source metadata or user media are emitted.
"""
import argparse
import json
import statistics
import time
from pathlib import Path

from player_session import Player, ROOT
from window_capture import window, u

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--output', type=Path, required=True)
parser.add_argument('--fixtures', type=Path, default=ROOT/'portable_config/cache/runtime/ui-scrolling')
parser.add_argument('--control-config', type=Path)
parser.add_argument('--runs', type=int, default=5)
parser.add_argument('--cadence-only', action='store_true')
parser.add_argument('--startup-only', action='store_true')
args = parser.parse_args()
out = args.output.resolve(); out.mkdir(parents=True, exist_ok=True)
fixtures = args.fixtures.resolve()
report = {}


def check_log(folder):
    log = (folder/'player.log').read_text(encoding='utf8', errors='replace')
    assert not any(s in log for s in ['Lua error', 'stack traceback', 'Error parsing']), 'script regression'


if not args.cadence_only:
    cases = {'current': []}
    if args.control_config:
        cases['control'] = ['--config-dir='+str(args.control_config.resolve())]
    samples = {label: {kind: [] for kind in ['image', 'video', 'audio']} for label in cases}
    for run in range(args.runs):
        for kind, name in [('image', 'photo.png'), ('video', 'video.mp4'), ('audio', 'tone.wav')]:
            fixture = fixtures/name
            assert fixture.is_file(), 'generate synthetic fixtures first'
            # Alternate ordering to reduce warm-cache/order bias.
            labels = list(cases)
            if run % 2:
                labels.reverse()
            for label in labels:
                folder = out/f'{label}-{kind}-{run}'
                start = time.perf_counter()
                with Player(folder, isolate_input=True, extra_args=cases[label]+[
                    '--mute=yes', '--msg-level=all=warn', '--autocreate-playlist=same', str(fixture),
                ]) as player:
                    deadline = start+10
                    while time.perf_counter() < deadline:
                        hwnd = window(player.proc.pid)
                        if hwnd and u.IsWindowVisible(hwnd):
                            break
                        time.sleep(.002)
                    else:
                        raise AssertionError('window startup timeout')
                    samples[label][kind].append(round((time.perf_counter()-start)*1000, 3))
                    # Let the first frame/compile/cache writes finish before
                    # shutdown, so one sample does not race the next launch.
                    time.sleep(.35)
                check_log(folder)
                time.sleep(.1)
    report['startup_ms'] = samples
    report['startup_median_ms'] = {label: {kind: statistics.median(values) for kind, values in modes.items()}
                                   for label, modes in samples.items()}

if not args.startup_only:
    folder = out/'cadence'
    playlist = fixtures/'covers.m3u'
    assert playlist.is_file(), 'generate synthetic covered-audio fixtures first'
    key = 'user-data/viewer/audio-layout'
    with Player(folder, isolate_input=True, extra_args=[
        '--mute=yes', '--msg-level=all=warn', '--pause=no', '--playlist='+str(playlist),
    ]) as player:
        player.wait(lambda: (player.prop(key) or {}).get('queue') == 18)
        time.sleep(1)
        player.cmd('set_property', 'user-data/viewer/debug-info', True)
        player.cmd('script-message-to', 'viewer_audio', 'toggle-playlist')
        time.sleep(.5)
        state = player.prop(key); pane = state['pane']
        player.cmd('mouse', round(pane['x']+pane['w']/2), round(pane['y']+pane['h']/2))
        scale = player.prop('display-hidpi-scale') or 1

        def center():
            state = player.prop(key)
            player.cmd('script-message-to', 'viewer_audio', 'wheel',
                       str((state['scroll']-state['scroll_max']/2)/(10*scale)))
            time.sleep(.3)

        center()
        for n in range(48):
            player.cmd('script-message-to', 'viewer_audio', 'wheel', '-3' if (n//12)%2 == 0 else '3')
            time.sleep(.07)
        center()
        # Seed from the current generation: an idle pre-input frame's old
        # timestamp must never count as an animation frame or a 300 ms stall.
        last = player.prop(key)['perf']['renders']
        start = time.perf_counter(); next_input = start; n = 0; rows = []
        while time.perf_counter()-start < 3:
            now = time.perf_counter()
            if now >= next_input:
                player.cmd('script-message-to', 'viewer_audio', 'wheel', '-3' if (n//12)%2 == 0 else '3')
                next_input = now+.07; n += 1
            state = player.prop(key); perf = state['perf']
            if perf['renders'] != last:
                rows.append({k: perf.get(k) for k in ['render_at', 'tick_ms', 'render_ms', 'playlist_art_ms']})
                last = perf['renders']
            time.sleep(.002)
        assert len(rows) > 20, 'insufficient moving samples'
        intervals = [(b['render_at']-a['render_at'])*1000 for a, b in zip(rows, rows[1:])]
        report['cadence'] = dict(scene_hz=1000/statistics.mean(intervals),
            interval_median_ms=statistics.median(intervals), interval_p90_ms=sorted(intervals)[int(.9*len(intervals))],
            tick_median_ms=statistics.median(r['tick_ms'] for r in rows),
            tick_p90_ms=sorted(r['tick_ms'] for r in rows)[int(.9*len(rows))])
        report['scene_samples'] = rows
    check_log(folder)

(out/'report.json').write_text(json.dumps(report, indent=2), encoding='utf8')
print(json.dumps({k: v for k, v in report.items() if k in ['startup_median_ms', 'cadence']}))
