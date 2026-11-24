# Bounded source cache for the 64K EXR

## Cause and implementation

The 65536x32768 ZIP-compressed RGB HALF EXR occupies 4,034,745,301 bytes on
disk, but its original samples take 12 GiB and its mip pyramid about 4 GiB.
The previous worker committed the whole pyramid and rejected it when it exceeded
70% of available RAM or half of total RAM. With 20.7 GiB free, that policy rejected
the source before trying allocation and the UI called it insufficient memory.

`image-tile-cache.h` now selects resident storage only below 512 MiB and one
quarter of available RAM. Larger sources use `image-disk-store.h`: exact packed
256x256 source/mip tiles, a 128 MiB CPU LRU, bounded decode staging and up to eight
bounded reduction jobs. Source HALF/FLOAT precision and the old linear mip
arithmetic are unchanged. Reads are batched before threaded upload conversion;
the existing neighboring-tile/adjacent-level GPU prefetch remains in use.

`cache/image-tiles-v1` has a 32 GiB total quota, inactive-cache eviction and a
512 MiB free-disk reserve. Active readers deny file deletion. New construction
is serialized; completed sources can be shared by multiple readers. Atomic
publication, source identity, header/length checks and pending-file cleanup
prevent reuse of incomplete/truncated/changed inputs. There are no per-tile
checksums for same-length disk corruption. Source changes rely on path, size,
modification time and reader semantic version, not a full source-content hash.

The Lua error path distinguishes disk capacity/quota/I/O failures from RAM
failures and reports cache waiting/building phases. The rebuilt worker and
runtime hash manifest are deployed. Prior unrelated working-tree edits remain.

## Measurements on this machine

Source: `C:\D\00-Temp-Downloads\Web_Downloads\starmap_2020_64k.exr`.

| Measurement | Result |
| --- | --- |
| Previous resident-worker observed peak | 16,413.77 MiB |
| New worker peak during cold cache build and interaction | 192.56 MiB |
| Cache file size | 17,183,150,080 bytes (~16.003 GiB) |
| First full-detail worker viewport, cache initially absent | 18.61 s |
| First full-detail worker viewport, reopening completed cache | 0.841 s |
| Warm-open source decoding | cache hit; decode_ms = 0 |
| First visits to six distant regions, presented pixel match | 65–83 ms cold run; 68–116 ms warm run |
| Subsequent visits/panning/128x magnification | typically 14–33 ms in these runs |
| Independent original-sample display comparison | maximum 1/255 channel error |
| Worker under a Windows 512 MiB commit limit, 40 distant regions | passed; 151.60 MiB peak commit |

Timing to full detail is not timing to initial window/preview. Cold above means
no application tile cache, not a flushed OS disk cache. The Windows filesystem
cache may use additional reclaimable RAM. Worker memory excludes mpv process
memory, GPU textures, and other open players. Job-limited transport testing is
not a screen measurement; separate presented-window tests supply pixel/latency
evidence. Results are not guarantees for other storage hardware.

## Regression evidence

- `image-disk-cache.py`: production disk/resident comparison is bit-exact at every
  pixel and mip for odd-sized HALF/FLOAT RGB/RGBA fixtures, including negative
  and >1 samples, alpha and tile edges. Warm reads perform no source decode.
  Truncated caches rebuild. Cancellation/source errors cannot publish caches;
  active readers prevent eviction, while unused caches can be removed at quota.
- `image-tile-large-interaction.py`: two runs, 38 presented-window checks each,
  at 100% and 12800%, distant regions and continuous panning; all passed against
  independent OpenEXR source samples.
- `image-cache-memory.py`: production worker constrained to 512 MiB commit;
  completed exact requests for 40 distant regions, exceeding CPU LRU capacity.
- `large-image-oracle.py`: original 790x18901 detail TIFF remains on the resident
  path; all four 100%/400% reference comparisons have zero pixel error.
- Build succeeded; `git diff --check` passed (pre-existing line-ending warnings).

Reports are under ignored `portable_config/cache/runtime/disk-exr-cold`,
`disk-exr-warm`, `disk-exr-memory-final`, and `disk-tiff-regression`. Tests use
their own processes/windows; existing user players were not closed. Reopen an
old player to replace its still-mapped resident-cache worker.

## Limits

First build still decodes the entire EXR and writes the exact pyramid; a
provisional overview is displayed until it finishes. It does not yet stream
exact level-0 regions ahead of cache completion. SSD cache reuse removes the
repeat full decode, but storage misses can still take time. Sources exceeding
the 32 GiB disk quota fail explicitly. Other GPUs/HDR outputs, mechanical/network
drives, real disk-full hardware conditions and power-loss durability have not
been newly validated. Existing unrelated fullscreen/window transition behavior
is outside this storage change.
