# UI cadence and startup audit

Scope: steady low frame rate while scrolling/sliding audio UI, and delayed
double-click media opening. Existing unrelated working-tree changes preserved.
Only synthetic media and isolated test processes were used; no user player was
controlled. Association commands directly start mpv; no extra launcher explains
the common delay.

## Findings and changes

- Explorer directory discovery held `on_load` until its reply or 500 ms timeout.
  It now runs alongside decoder startup. Existing source/order checks remain;
  adapters avoid competing discovery while it is pending.
- Audio UI synchronously submitted overlays and rebuilt progress pixels.
  Immutable asynchronous upload packets, bounded to two outstanding frames,
  avoid per-overlay waits. Repeated progress rows are copied exactly.
- Crossing a playlist row reassigned visible artwork slots, rescaling several
  covers together. Warm scrolling still spent up to 30.468 ms on artwork.
  An 8 MiB render-key cache now reuses pixels across slots; the same test's maximum
  was 0.130 ms. The atlas copies already-scaled, nonoverlapping rows.
- Artwork extraction had no concurrency cap. It now runs at most two tasks,
  with single-thread decoder/filter/output settings.
- Shared animation clocks use absolute deadlines without catch-up bursts.
  Observed render properties avoid repeated synchronous reads on hot paths.

## Measurements

Startup comparison used two runs per type in each configuration, same synthetic
fixtures and settings. The control restored only blocking directory discovery.
Metric: process launch to visible native window, not full source decode or all
pixels being ready. Small sample, not a universal latency guarantee.

| Type | Blocking median | Parallel median |
| --- | ---: | ---: |
| Image | 377 ms | 352.5 ms |
| Video | 442.5 ms | 369 ms |
| Audio | 522.5 ms | 398.5 ms |

Playing covered-audio playlist, 200% DPI, wheel input every 70 ms, 3-second
sampling after warmup: the original reported 44.69/s and 53.50/s incorrectly
included an old idle frame before input, adding roughly 300 ms to the interval.
Excluding that stale record gives 48.88/s before thumbnail reuse and 58.59/s
afterward. The follow-up benchmark seeds the current render generation before
input so it cannot count this idle interval. Median whole tick was 9.205 ms,
render p90 10.921 ms. Earlier
pre-optimization run measured about 34.75 scene updates/s and 22.4 ms median
whole tick, but this was not an interleaved controlled comparison. DXGI Present
ran near 60 Hz even while scenes updated slower; it cannot prove UI smoothness.
Diagnostic polling contributes overhead. These are scene-update measurements,
not proof of a perfectly paced stream of presented pixels.

## Validation

- `tests/audio-raster.lua`: 45 progress raster cases exactly equal to the prior
  algorithm; thumbnail slot reuse, play/pause badges and clipped atlas pixels
  equal direct raster output; asynchronous buffers immutable, queue bounded.
- `tests/ui-motion.lua`: trajectory invariants passed after clock changes.
- `tests/playlist-discovery.lua`: 7 checks passed, including nonblocking load,
  timeout/cancellation and superseded-source handling.
- `tests/ui-scrolling.py`: full isolated-player regression passed after final
  changes (current row, scrolling/panels, synthetic covers and script errors).
- `tests/explorer-playlist.py`: 11 cases passed after asynchronous discovery.
- Scoped `git diff --check` passed.

Generate synthetic fixtures with `tests/ui-scrolling.py --output
portable_config/cache/runtime/ui-scrolling`. Run Lua checks using mpv with
`--load-scripts=no --idle=yes --vo=null --ao=null --config-dir=portable_config`
and `--script=portable_config/tests/audio-raster.lua` (or the other Lua test).
Local numeric timing reports and synthetic test logs are under the ignored
`portable_config/cache/runtime/ui-cadence` directory.

Unverified: game/GPU saturation, other refresh rates/drivers, slow disks/network
media, cold filesystem cache, and first fully decoded frames of large real
sources. These fixes reduce measured avoidable work; they do not eliminate all
startup time or establish glitch-free audio under every competing workload.

## Follow-up: cached decoration, startup overlap and persistent themes

The remaining playlist CPU cost included reconstructing 48 stationary scroll
shadow contours every tick. `viewer-style.lua` now retains their exact ASS bytes
in a 16-entry cache keyed by viewport, scale, visible edges and event-prefix
state. Video header gradient strips are likewise retained until geometry changes.
Refresh rates are observed once instead of synchronously queried every tick.
The dormant audio scene stops its animation clock during image/video playback;
returning to audio restarts it.

The same warmed scene benchmark's whole-tick median fell from 7.82 ms to 3.85 ms
after caching contours. Corrected scene rates for those two runs were 59.67/s
in both cases: the gain is CPU headroom, not a fictitious 54-to-60 improvement.
The final reproducible run measured 59.99 scene updates/s, 16.667 ms median and
17.118 ms p90 inter-update interval, 4.443 ms median / 5.110 ms p90 whole tick.

Startup trace placed roughly 146 ms in GPU context creation on this machine.
Omitting the audio script did not materially improve image/video startup, so
lazy-loading the entire audio UI was not adopted. Image geometry and shader
uniforms still initialize in `on_preloaded`; ASS construction is deferred to the
next script turn so it need not block GPU setup. Compiled GPU programs persist
in project-local `cache/gpu`.

Audio backgrounds now persist as immutable, versioned BMPs by the existing
deterministic theme fingerprint. Cache hits read the header and 192 luminance
samples instead of regenerating 3.18 million pixels. Pixel generation and
sub-code-value dither are unchanged. Publication uses a completed temporary file
and atomic rename; concurrent publishers reuse the winner. An open reader pins
the selected cache file against Windows deletion until another theme/clear.
Retention targets four files (~49 MiB); locked files may temporarily exceed
this target and are retried on a future cache miss. Temporary fallback files
remain process-local and are cleaned up. A synthetic preparation check measured
15.21 ms for the prior generator and 1.208 ms for a persistent cache hit. Cold
generation still pays the full computation and write cost.

Five alternating startup runs per type, with directory discovery enabled and
350 ms settling before shutdown, gave these visible-window medians:

| Type | Control | Current |
| --- | ---: | ---: |
| Image | 350.623 ms | 341.871 ms |
| Video | 365.590 ms | 385.560 ms |
| Audio | 394.691 ms | 399.673 ms |

The control retained pre-follow-up image preload behavior, shader cache settings
and audio theme generation. These samples do NOT demonstrate a reliable overall
video/audio launch reduction. Local work is reduced, but driver setup, decoding,
filesystem and scheduling remain. Window visibility is also not first-pixel
readiness. An earlier immediate-shutdown run was substantially noisier and is
not used for the table.

Additional checks passed:

- `tests/ui-style.lua`: 48 exact ASS comparisons, hits/eviction, fractional
  positions, scales and event separators.
- `tests/audio-theme-cache.py`: byte-for-byte cold/warm equality, an independent
  pre-change raster SHA-256, exact luminance grid, corrupt-cache fallback,
  retention budget and concurrent publication using only generated data.
- `tests/ui-motion.lua`, `tests/audio-raster.lua`, and the full
  `tests/ui-scrolling.py` regression after the follow-up changes.
- Initial synthetic image/video windows each exposed only one sampled client
  size over 500 ms with no explicit geometry; audio → image → video → audio
  restored the animation clock and fully opened the drawer. Sampling does not
  establish that no unsampled presentation transient ever occurs.

Repeat numeric measurements with `tests/ui-performance.py --output <directory>`
after generating the fixtures above. `--control-config <directory>` alternates
launches against a supplied control; `--cadence-only` and `--startup-only`
separate the two measurements. It emits numeric summaries and keeps all media
and raw logs local. No game's concurrent load or high-refresh display has been
validated in this audit.
