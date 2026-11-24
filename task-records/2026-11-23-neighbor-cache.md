# Adjacent comparison cache — 2026-11-23

Implemented on the existing uncommitted rendering/content-routing work without
reverting or committing it. No user player or Explorer process was stopped.

## Behavior and ownership

- Current, previous and next playlist entries are the cache working set. Native
  media prefetches three seconds of original packets around the last position,
  one background job at a time after 500 ms idle. Revisits use original cached
  bytes and restore position; no transcoding. EOF advance does not resume an old
  comparison position. URL sources are not prefetched.
- Source byte blocks are limited to 48 MiB/source and 144 MiB total, globally
  enforced even with in-flight requests. Three indexed source objects; 120-second
  idle expiry, 90-second warm-label expiry. LRU data is disposable. Brief source
  opens validate identity and do not hold originals locked between reads.
- Tiled TIFF/EXR workers persist for neighboring items. A conservative 768 MiB
  source-storage reservation limits the pool, separate from transport/decoding
  buffers and GPU memory. Unvisited giant images are not fully decoded in the
  background. Already visited EXR retains its bounded disk-tile LRU and session.
- A revisit reconnects the existing worker, retains its shader/slot generations,
  skips the provisional overview and prioritizes original visible pages. Camera
  position and zoom restore in one uniform publication. Low-resolution cached
  overviews never replace a previously sharp revisit.
- Source size/mtime changes invalidate sessions/poses. Leaving the neighbor range
  cancels readers; closing the player cancels all pooled workers. Camera history
  contains at most 32 records. PNG/JPEG/PSD use byte read-ahead and remembered
  camera, not a new decoded-image cache.

Two bugs found during acceptance were fixed: a delayed file-mode notification
reset restored image zoom, and publishing fit before the saved camera exposed a
wrong-size intermediate frame. Tiled readers now release original file handles
after decoding so an editor can replace a retained image.

## Measurements

`tests/neighbor-cache.py`:

- Four patterned TIFF round trips: first exact presented patch approximately
  201–207 ms. All sampled transition patches match either the outgoing or incoming
  exact frame, maximum difference 0. Worker completion was later, around 305–312
  ms; it is not substituted for first-sharp presentation timing.
- Remembered zoom, neighbor eviction, file replacement (changed dimensions) and
  native PNG return pixels all pass. Audio/video return to 7/5 seconds respectively.
- Real playback byte-cache hits increase 44 → 58 while misses stay 2: the cached
  source bytes were reused, not merely labeled ready. Mixed-playlist testing
  explicitly chooses list playback mode because audio otherwise defaults to shuffle.

`tests/neighbor-large-cache.py`:

- Supplied `starmap_2020_64k.exr`, alternating with the existing JFIF: three returns
  at 100% present exact cached detail in approximately 101 ms. Independent EXR
  original-pixel comparison is within 1/255; sampled transition errors are 0.
  Same worker/shader, disk cache reused, peak worker RAM about 118.2 MiB.
- Supplied `详情页.tif`, alternating with `详情页-1.tif`: three returns at 100%
  present exact detail in approximately 117–207 ms; transition errors 0. Same
  worker/shader, about 228 MiB source pyramid and 254 MiB peak worker RAM.
- Original files were not copied, rewritten or changed. These are real window
  readbacks on the current D3D11/SDR setup, not physical scan-out certification.
  Window capture and IPC overhead are included; these are not universal latency
  guarantees or cold-disk benchmarks.

`tests/media-byte-cache.py`: 224 MiB across four synthetic sources; exact ranged
reads, revisit hits, source replacement and global LRU eviction pass. Peak cached
bytes reach exactly 144 MiB and never exceed the cap. Synthetic large files are
removed afterward.

`tests/content-routing.py`: 31 renamed valid files and four invalid files still
pass. `tests/image-composite-source.py`: TIFF compression/byte order/BigTIFF,
PSD/PSB merged RAW/RLE/ZIP/prediction, preserved ICC bytes and range reads pass.

Reports/fixtures are under ignored `portable_config/cache/runtime/neighbor-cache`,
`neighbor-large-cache`, `media-byte-cache` and `neighbor-composite-final`.
Native helper binaries were rebuilt with safe replacement for running players.

## Limits

This reduces repeated loading; it is not zero-time switching. mpv still reopens
audio/video decoders and uploads/revalidates GPU pages. Original native images
may still need decoding, even when byte data is hot. Three seconds may exceed
the byte allowance at high bitrates; keyframe/metadata probing may extend outside
the requested window. Never promise every codec instant startup.

Huge unvisited files, memory-budget evictions, changed sources and a new player
session still require preparation. HDR output, device loss, all codecs and remote
media were not certified in this change. Retained GPU caches can use up to the
existing per-image page budget; the 768 MiB pool limit covers CPU source storage,
not total process or graphics memory.
