# Media source contract

## Picture format expansion (2026-11-23)

Scope is picture viewing. PDF and OFD document extensions are deliberately NOT
registered or enabled. AI remains an image format; an Illustrator file may
contain PDF-compatible or PostScript data without enabling general PDF viewing.
DDX remains unresolved and is not mapped to DDS by filename alone.

| Picture type | Production reader and verified scope |
| --- | --- |
| JNG, KOA, CUT, WAP/WBMP/WBM, PCT/PICT | Isolated FreeImage decoder, lossless TIFF transport; synthetic pixel/service/player tests |
| MNG | First image only; animation/timing is not implemented |
| SKA | CxImage indexed bitmap layout, exact length/header/palette validation, original pixels preserved |
| TBI | Taobao image alias; actual JPEG/PNG signatures take precedence, bytes and ICC retained |
| WDP/JXR | JPEG XR content probe and decoder; lossless synthetic RGB roundtrip verified |
| RAW and camera suffixes | LibRaw via FreeImage, full-resolution RGB48 with linear sRGB ICC; synthetic CFA DNG validated, not a full camera-model corpus |
| G3 | Raw Group 3 fax, conventional 1728-column layout; exact monochrome pixel oracle. Arbitrary headerless widths cannot be inferred reliably |
| WMF | Windows metafile rasterization; placeable bounds/checksum/units validated and explicit output size supplied |
| AI/EPS | PDF-compatible AI uses the SVG tile transport with MuPDF vector rerendering at the requested zoom; PostScript AI/EPS uses Ghostscript at a fixed 144 DPI. Illustrator-only private data without a renderable PDF/PostScript representation is unsupported |
| SVG | Production lazy vector tiles, rerendered from parsed geometry at the requested mip level; see below |
| PCD, RAS, SGI, PGX | Existing native decoders retained; added discovery/association entries, no new exhaustive corpus validation |
| DDS, JLS, XWD, RGB/RGBA/BW | Extension-free native byte input; DDS, JPEG-LS, XWD and SGI content signatures select the reader |
| TARGA, HDP | TGA and JPEG XR aliases, validated by the isolated FreeImage reader |
| LBM/IFF | IFF ILBM/PBM bitmap content, first frame converted losslessly; this avoids mpv classifying the IFF demuxer as moving video |
| GEM/IMG, PIX, PIC | GEM raster, Alias PIX, BRender PIX and Pictor only; headers select the codec, payload decoding validates it. IMG disk images and unrelated PIC encodings are not advertised |
| FITS/FIT/FTS | First image HDU through FFmpeg FITS decoder, 16-bit TIFF transport; scientific intensity mapping is the decoder default, not an astronomical stretch editor or original floating-point data export |

The registry now contains 104 image **extensions**, not 104 independent codecs.
This addition covers DDS, JLS, XWD, LBM, TARGA, RGB, RGBA, BW, HDP,
CRW, NRW, PEF, SR2, SRF, SRW, MRW, ERF, MEF, MOS, IIQ, 3FR, DCR, KDC,
RWL, X3F, FITS, FIT, FTS, GEM, IMG, PIX and PIC. Camera discovery hints are
shared by Lua and native probes through `windows/camera-raw-extensions.conf`.
Known PNG/JPEG signatures always override these names. TIFF-based camera
containers are validated by LibRaw, rather than presenting an embedded preview.
The 16 new camera aliases were tested using identical synthetic CFA DNG bytes;
this proves routing and RGB48 preservation, not coverage of every manufacturer's
compression, sensor or camera model. Actual RAW decoding follows the bundled
LibRaw version's supported camera matrix.

Weak GEM/Alias headers are only routing hints. GEM packet completeness and
Alias row/run/pixel completeness are checked before FFmpeg because the decoders
may otherwise return partial images on premature EOF. Pictor also validates
palette, raw pixel lengths and compressed block/run boundaries before decoding.
Other malformed payloads must fail their selected decoder.

`viewer-image-codecs.cpp` uses the runtime plugin name to resolve RAW. The
packaged FreeImage omits G3 and renumbers later plugin IDs, whereas its installed
header retains the old numeric constants. Using FIF_RAW incorrectly selected
WebP and could attach a linear profile to ordinary WebP. A regression now checks
both CFA DNG precision/profile and lossless WebP without retagging.

`image-codec-source.h` adapts both bitmap and picture-artwork renderers through
the same seekable media source used by playback and thumbnails. Each converter
runs in a kill-on-close Windows job (2 GiB process limit, 60-second deadline).
Output publication is atomic; failed and timed-out artwork workspaces are
removed. Originals are never modified. Recognized signatures win over suffixes;
headerless formats still require decoder validation. The shared sniff reads at
most 4096 bytes, including an SVG root after BOM/XML declaration/comments;
it does not identify a TypeScript string containing `<svg` as SVG.

`build-image-codecs.py`, `build-document-codecs.py` and `build-vector-worker.py`
package isolated runtime dependencies, license files and hash manifests. The
artwork helper copies source bytes to a fixed private basename before invoking
ImageMagick, preventing filename expressions from selecting a different source.
Its WMF/G3 path disables delegates; AI uses an explicit Ghostscript invocation
with SAFER. PDF/OFD are absent from the exposed format/association registries.
Redistribution must comply with the included upstream licenses (including
Ghostscript); these dependencies are not relicensed by this project.

### SVG dynamic detail and finite coordinate range

`vector-runtime/viewer-vector-worker.exe` shares the existing generation-tagged
image tile protocol, camera, color pipeline and native-image handoff. It retains
parsed SVG geometry and rasterizes only missing 256x256 tiles at the selected
scale. A 16-pixel rendering border is discarded around each tile. CPU tiles use
a bounded 128 MiB LRU, with 576 GPU slots (288 MiB) and a bounded R32F page table.
There is no giant whole-image raster or disk pyramid to build. SVG raster colors
are converted from premultiplied sRGB to the same linear working pixels as the
image renderer; native mpv output management and canvas composition remain active.

PDF-compatible `.ai` files use the same virtual grid and viewport packets. MuPDF
retains the first PDF page and rerenders missing tiles from its vector commands;
concurrent tile requests serialize access to the page context. The initial
logical size matches the earlier 144-DPI view (two pixels per PDF point).
Synthetic 0.1-logical-pixel detail resolves with crisp white/black boundaries
at 128x and 512x zoom. PostScript AI/EPS and proprietary-only Illustrator data
remain outside this dynamic PDF path. MuPDF converts page color to sRGB working
pixels before mpv output color management; exact Illustrator color parity has
not been measured on a real monitor.

The virtual finest grid has a maximum edge of 524288 pixels; it is an address
space, not allocated image storage. Original SVG dimensions remain authoritative
for window sizing and 100% display. The UI zoom limit prevents enlarging a finest
virtual texel beyond one screen pixel. A 1000x1000 SVG therefore reaches 52428.8%;
other documents have a different finite maximum. Small shapes are rerendered
from vectors at every requested level. Transforms normalize large viewBox
coordinates into this bounded device grid, avoiding the former huge Cairo
translation/extent instead of silently returning a blank viewport.

The real-window regression uses a 1000x1000 SVG with a 1e12-coordinate viewBox
and a 0.1-CSS-pixel stripe. Detail resolves at 2x, 16x, 64x, 128x, 256x, 512x and 524.288x,
including reverse zoom and a native-image switch/revisit. Measured viewport
resolution in the initial tested run was 16–172 ms. Rendering is asynchronous: an already
available coarser tile can appear briefly while new detail is rasterized. This
is not a guarantee of zero-latency rendering of arbitrary complex SVG filters,
fonts or external resources. Complex filter seam behavior, all SVG feature
combinations, HDR displays and GPU device loss have not had comprehensive tests.

The older `viewer-vector-render.cpp` standalone ROI experiment is not the
production SVG path; its extreme-region rejection does not describe this worker.
No missing-composite Photoshop layer renderer was added in this change.

Reproducible checks (synthetic media only):

- `tests/legacy-image-codecs.py`: bitmap pixel equality, ICC, renamed inputs,
  invalid content, JPEG XR, SKA, actual player opening for each sample and TBI.
- `tests/raw-camera-codecs.py`: full-size CFA DNG RGB48, linear ICC TRCs,
  renamed DNG content detection, 16 additional camera aliases, and the WebP plugin-ID regression.
- `tests/extra-picture-formats.py`: 18 real encoded synthetic samples, exact
  decoded pixels except lossy DDS (dimensions only), content under misleading
  names, 64 PNG/JPEG rename cases, isolated players, cover-worker thumbnails,
  and 8 invalid/truncated legacy payload rejections. All passed, alongside
  legacy bitmap, AI/WMF/G3, RAW and real-window SVG regressions. This is not an HDR/display
  colorimetric measurement or an exhaustive legacy subtype corpus.
- `tests/image-format-expansion.py`: AI PDF/PS, WMF dimensions and color, G3
  exact rows, invalid files, portable runtime with toolchain removed from PATH,
  and isolated player opening.
- `tests/svg-dynamic.py`: actual presented-window pixels, huge viewBox,
  high-zoom detail and source handoff/revisit.
- `tests/image-codec-thumbnails.py`: actual cover worker for 15 synthetic
  picture samples; AI/WMF thumbnail color checks.

Windows thumbnail hooks for the new picture extensions were updated using the
existing scoped installer. User-selected default applications were not changed.
File associations/decoder presence are not proof of every subtype's fidelity.
The existing TIFF/PSD/PSB composite regression passed. The 44-pose TIFF tile
regression (including resizing/fullscreen/restoration) also passed with no new
interaction uploads; observed p50/p95 response was 17.4/34.9 ms.

All features distinguish source identity from decoder input:

* `path`: the original local file (or original remote resource). Use for display,
  file size/mtime, Explorer actions, playlist identity, fingerprints and sidecars.
* `input`: a seekable standard media resource. Use for mpv, ffprobe, FFmpeg and
  other decoders. Never infer a local filename from this value or write to it.

Lua consumers load `script-modules/viewer-media-source.lua`. `path(value)`
normalizes local paths. `input(path)` preserves ordinary local playback paths;
only content requiring an adapter uses the service for playback. For external
analysis, `prepare(path, callback)` asynchronously resolves a seekable byte URL,
and `byte_input(path)` returns it once the service is ready (or nil). Remote URLs
remain unchanged. Audio analysis items carry both `path` and `input`.
FFmpeg can select image2 from a misleading filename even when the file contains
MP3: all local analysis and thumbnail inputs therefore use extension-free byte
URLs. `RawSource` exposes unmodified bytes for ordinary media. New decoding features must use this contract;
adding raw `ffmpeg -i item.path` bypasses format adapters.

The single script `scripts/viewer-media-source.lua` owns service startup and
shutdown. Its `on_load` hook sets only `stream-open-filename`, preserving mpv's
original `path`, filename and playlist. Native consumers use the RAII
`media_source::Input` in `windows/media-source-client.h`. Both clients read the
same `windows/media-source-formats.conf` adapter registry. Native thumbnail jobs
own a short-lived service; player readers share one service for that player.

`windows/media-source.cpp` exposes a `MediaSource` interface (read by byte offset,
size, standard media type). `NcmSource` implements the NCM envelope. To add a
wrapper format, implement this interface, register a decoder factory in
`openSource`, declare its canonical format/extensions and add its content signature
to `media-signatures.conf`. Lua and native clients share the shared signature rules (fixed tests within 64 bytes, a bounded 4096-byte
SVG/DNG probe). Recognized content takes priority. Suffixes may suggest a
validating legacy/artwork decoder when no signature is available; they never
force recognized PNG/JPEG content through a different decoder. Unknown decoder ids are rejected. A signature is a routing hint,
not successful validation: readers still validate headers and decode pixels/tracks.
Unknown/ambiguous signatures go to the ordinary decoder. Playback, artwork, spectrum and information
presentation do not add format-specific branches.

## Categories and directory playlists

### Adjacent comparison cache

`viewer-neighbor-cache.lua` warms the previous and next local playlist entries
after 500 ms of settling. One cancellable FFmpeg packet-copy job reads three
seconds around the saved position (starting 0.5 seconds before it); new entries
start at zero. No transcoding or output color conversion occurs. A warm entry
uses the seekable byte URL for playback too, while mpv retains its original path,
tracks and metadata. Ordinary uncached playback retains its local path.
User-initiated returns restore the session position; natural EOF advancement and
explicit start options retain their normal behavior. Remote sources are excluded.

The source service stores unchanged 256 KiB blocks, at most 48 MiB per source
and 144 MiB globally, including concurrently active readers. It retains at most
three indexed source objects, expires idle entries after 120 seconds, and uses
LRU eviction. Warm labels expire earlier, after 90 seconds. Three seconds is a
read-ahead target, not a guarantee for arbitrary bitrates/GOPs or slow storage.
Metadata probing/seek may read outside that interval. No audio/video decoder or
decoded-frame session is retained; reopening a decoder still costs time.
Original file handles are opened only for cache misses and closed immediately;
file identity is verified before reading. New source size/mtime invalidates the
byte source. The authenticated local `/cache-stats` endpoint exposes byte counts
and hits/misses for regression verification.

The byte LRU releases its global mutex before a cold block's disk/decryption read
and rechecks the key before insertion. Parallel misses for one key may do duplicate
I/O, but only one block is accounted. Cached requests remain independent of slow
neighbor/analysis reads. The source-index mutex likewise does not cover adapter
construction/header I/O. Per-source/global limits remain 48/144 MiB; native data
and content/color metadata are unchanged. `tests/media-cache-contention.py`
reproduces the former global-lock stall and verifies cached read latency plus
duplicate-miss accounting; `tests/media-byte-cache.py` verifies exact ranges,
eviction budgets and replacement invalidation.

TIFF/EXR use a separate pool in `viewer-image-stream.lua`: only current/previous/
next sessions survive, with a conservative 768 MiB source-pyramid/LRU reservation
budget, excluding decoder/transport buffers and GPU storage. Small adjacent
images may decode ahead; an unvisited giant image never starts a multi-GiB build
speculatively. Visited giant sources keep their bounded disk reader and recent
viewport tiles. Completed decoders release original file handles. Sources are
invalidated by size/mtime and sessions outside the neighbor set are cancelled.
All workers are terminated when the owning player exits.

Revisiting a tiled image reconnects its existing worker and immutable shader,
retaining original GPU page identities and upload generations. It skips the
low-resolution preview, restores the saved camera before one atomic uniform
publication, and replays exact visible pages into the same slots before other
pages. Replay also allows recovery when GPU resources have been recreated.
Worker `viewport` status describes CPU sends, not first visible pixels. Only
presented-window pixel tests establish the display result. Native PNG/JPEG/PSD
images reuse original byte read-ahead and camera state, not decoded image tiles.
Camera records are bounded to 32 entries and checked against source size/mtime.

Tests: `neighbor-cache.py` checks presented image handoffs, camera restoration,
native PNG pixels, source replacement/eviction, audio/video positions and real
byte-cache hits. `neighbor-large-cache.py --source <image> --neighbor <same-folder
image>` compares 100% original pixels and presented revisit frames.
`media-byte-cache.py` checks exact range bytes, per-source/global eviction and
source replacement with 224 MiB of synthetic input. See the
[measured comparison report](../task-records/2026-11-23-neighbor-cache.md).

### Layered TIFF and Photoshop merged images

`image-composite-source.h` serves TIFF/PSD/PSB through the same seekable input
service. It reads saved merged pixels, skips layer data, and never modifies the
document or approximates Photoshop blending. TIFF exposes the first directory's
strips/tiles using a compact replacement directory, retaining decoder tags,
orientation and ICC. Classic TIFF (both endian orders) and BigTIFF are accepted;
the resulting single-image TIFF must fit 32-bit offsets. Multipage files show
the first page. Ancillary EXIF/XMP, thumbnails and SubIFDs are not forwarded.

PSD/PSB retain color-mode data and resources including ICC. PSB headers and RLE
row lengths are normalized for the PSD decoder. RAW/RLE stay source-backed;
ZIP and 8/16-bit ZIP prediction expand losslessly, with 256 MiB per-image and
384 MiB per-service decoded ZIP budgets. 32-bit ZIP prediction and PSB RLE rows
over 65535 compressed bytes are rejected. Other bit depths/color modes remain
subject to the bundled decoder. HasRealMergedData=false in Version Info is
rejected: save with Maximize Compatibility; missing merged images are not
reconstructed from layers.

Bounded TIFF-directory and PSD-header dimension reads in viewer-metadata.lua
avoid decoding pixels just to discover dimensions. TIFF above 16000 pixels on
either axis now uses the full-resolution viewport reader described below.
The older 16000-pixel safety filter remains for formats without a region reader
(including oversized PSD/PSB); that fallback does not provide original-pixel zoom.

`tests/image-composite-source.py --output <directory> [--sample <TIFF>]` compares
pixels for TIFF RAW/LZW/PackBits/Deflate, BigTIFF and big-endian TIFF, preserves
ICC, checks byte ranges, and validates PSD/PSB RAW/RLE/ZIP/prediction fixtures.
The supplied 3,343,105,308-byte TIFF exposes 44,795,586 bytes (216 bytes of metadata).
All 790x18901 merged RGB pixels match the original strip exactly. The former
669x16000 display proxy is superseded for this TIFF by original-resolution regions.
PSD/PSB validation uses generated fixtures; arbitrary Photoshop documents and
all CMYK/Lab/HDR/profile combinations have not been validated.

### Bounded EXR/TIFF source cache and GPU pages

`viewer-image-stream.lua` runs before the ordinary virtual-input adapter. Local
EXR and supported RGB/RGBA TIFF saved composites use `viewer-image-worker-v4.exe`
(protocol 5). The original path and directory playlist remain authoritative;
unsupported/corrupt images stay selected on an error canvas, never silently open
a neighbor. GPU-next is required. The ordinary PSD/PSB merged-image adapter is
unchanged; this is not a general Photoshop layer compositor.

TIFF routing no longer changes at 16000 pixels: adjacent 790x18901 and
790x15129 composites share the same renderer. Small TIFF layouts outside this
reader (grayscale, CMYK, orientation, etc.) retain the native decoder when its
dimensions fit the native limit; malformed data/ICC is not silently ignored.
During a file change, disconnect the old producer (parking neighboring sessions)
but retain its renderer and geometry. `on_preloaded` is not a presented-frame
boundary: the VO can still redraw the old packet after that hook. Each generated
hybrid shader reconstructs packets and handles native photographs in the same
hook object, dispatching from the actual MAIN dimensions/signature. Native
camera updates cannot reshape the retained tile view. Ordinary images retain
this hybrid and their normal color conversion; PREOUTPUT does not apply native
coverage a second time to reconstructed tile output. Generated shader files are
immutable and bounded to four (three neighboring sources plus one outgoing
renderer), with cleanup on shutdown. Packets include a source
instance token split into three exactly representable integers; a previous file's
last packet cannot initialize the new GPU cache. See [packet handoff regression](../task-records/2026-11-23-image-packet-handoff.md).

The worker reads TIFF's saved first merged image through its compact IFD adapter,
skipping private layer data. The supplied 3.34 GB TIFF contains only 44.8 MB of
RGB merged pixels (790x18901). Untagged RGB8/16 uses an exact sRGB decoding LUT;
embedded ICC still uses LittleCMS. Known sRGB/P3/Adobe RGB/Rec.2020 matrix profiles
retain their gamut; other ICC uses a Rec.2020 working space. Invalid ICC errors.
Associated alpha is unpremultiplied for input conversion and premultiplied for
filtering. OpenEXR uses up to 12 decoder threads. Disk decoding bounds packed
staging to 64 MiB (at least two rows); resident decoding uses 256-row batches. The supplied
RGB HALF EXR is stored as native packed HALF without expanding to float32; EXR
with other channel types/chromaticities uses transformed float32.

Full original pixels and 2x area-average mips use two storage paths. At most
512 MiB and one quarter of available physical RAM can use the resident path;
allocation failure also falls back to disk. Larger images use `image-disk-store.h`
with fixed 256x256 packed tiles in `cache/image-tiles-v1`. Level 0 preserves the
same HALF/FLOAT working values as the resident path, including negative/HDR
values and alpha. Mips retain the same premultiplied linear arithmetic and
rounding. This changes storage, not color management or the 1:1 pixel source.

The disk path decodes bounded scanline bands, writes original tiles, then builds
mips with up to eight bounded tile jobs. It never maps or allocates the entire
pyramid. During viewing, an LRU holds at most 128 MiB of source tile data, plus
one in-flight upload batch and transient decoding/transport buffers. Tile reads
precede parallel conversion: no per-pixel I/O or shared LRU mutation on threads.
The Windows filesystem cache is separate and reclaimable.

The 64K RGB HALF source still contains 12 GiB of original pixels plus about
4 GiB of mips, now in a reusable ~16.003 GiB disk cache. The 790x18901 TIFF stays
on its ~228 MiB resident path. Disk caches have a 32 GiB installation-wide limit;
inactive least-recently-opened files are evicted when needed. Active handles
prohibit deletion. Construction is serialized per installation to prevent
concurrent disk reservations; completed readers remain concurrent. New caches
also require a 512 MiB free-space reserve. Sources exceeding the disk budget,
or a budget occupied by open images, report a specific error, never unlimited spill.

Cache names include source path, size, modification time and reader semantics;
headers validate layout/version and exact file length. Source identity is checked
before/after construction. Only fully written, flushed files are atomically
published. Interrupted `.pending` files are never reused and are reclaimed by
the next construction. Changed sources and truncated/header-invalid caches
rebuild. There is no per-tile checksum against same-length disk bit corruption.
First construction still decodes the original and writes all levels, with a
bounded overview visible meanwhile. Warm opens reuse exact tiles. The older
disk-ROI implementation remains unused by the production script.

256x256 GPU pages live in persistent libplacebo STORAGE textures. Up to 1024
rgba16f slots consume 512 MiB. If every mip fits (418 pages for the supplied TIFF),
all pages are pinned: subsequent zoom/pan sends **zero image pixels**. Otherwise
coarse levels are pinned, visible pages use LRU with one-page overscan, and adjacent
zoom levels are prefetched. Slots carry source coordinates and packet generations;
a stale page-table entry cannot display a reused slot. Redraws are idempotent and
older packet generations cannot overwrite newer slots.

Each incremental packet is 1024x1025 planar `gbrapf32`, at most 16 tiles, about
16.0 MiB including metadata. Encoded extended sRGB, declared working primaries,
full range and premultiplied alpha preserve the existing output contract. MAIN
copies encoded texels into GPU storage without an extra half-float linear/encoded
round trip. At 100% and above it returns exact stored texels; below 100% it decodes
samples, interpolates the linear mip pyramid and re-encodes once. Native mpv still
performs output color management and canvas composition. No source-color gray
fill, exposure compensation, ICC/HDR disabling or delayed boundary mask is used.
The GPU display pipeline still has half intermediates: this is not lossless
float32/16-bit export, and zoom cannot invent detail beyond the original pixels.

The header/listener become ready before pixel allocation and decoding, so the
window can open at its final source-derived size during loading. Source geometry
is not inferred from the square packet. The shader is installed in on_preloaded;
empty packets keep the VO clock alive until the current shader's executed upload
pass is confirmed. Fixed packet-count/timestamp handshakes are forbidden. Frame
dropping and interpolation are disabled for this packet input only. Camera updates remain
atomic uniforms; requests are published at up to 60 Hz. Pausing a fully resident
image does not stop GPU camera redraws. The CPU status reports **sent** pages,
not GPU acknowledgment; acceptance uses the shader's test-only `audit_pages`
map AND independent pixel comparisons after resize/fullscreen/restore. MAIN may
already be cropped by libplacebo: the packet input must stay uncropped using fixed
native geometry. Signature/dimension guards reject malformed uploads. Chrome
margins belong to the final display shader, not native packet cropping.

Small resident allocations retry transient commit shortages for at most two
seconds, then use disk. Disk capacity/quota/I/O failures have distinct feedback,
not a misleading RAM error. Errors remain visible instead of disappearing into
a gray canvas. Final decode_ms belongs to viewport status, not the early
ready message. On quit retain the last renderer/geometry until VO teardown;
file-local geometry restoration would otherwise reshape the last visible frame.

The tile path now publishes a `preview` phase before full EXR decoding. Its
bounded float overview shares the exact image's coordinate and color pipeline;
it cannot replace level-0 detail. Cold previews sample scanlines, while subsequent
opens reuse the exact reduced image saved after full decoding. Cache records in
`cache/image-previews-v1` are at most 512x512 RGBA float, atomically published
under a per-source lock and trimmed to 256 MiB. They are separate from the
full-resolution RAM/disk storage. The source worker also exposes
`--preview source output.png` for the content-validated Shell cover pipeline.
Only that PNG export applies an SDR sRGB output transform. Taskbar icons for
tiled sources request this source cover rather than capturing the loading window.
See `tests/image-previews.py` for actual presented-window, installed-HICON and
Windows Shell pixel verification; application-cache-cold is not disk-cache-cold.

Press **1** / **原始大小（1:1）** for one source pixel per display pixel. The ceiling
is at least 12800% of original pixels, including 64K sources. Original-coordinate
sampling has no fixed 4096x2560 ROI resolution cap. Copy-visible/save-window
behavior is unchanged; copying the original file preserves all original data.
Switching restores file-local transport state and parks eligible neighboring
workers; eviction/close aborts them.

Supported native readers remain scanline RGB(A) EXR with full-resolution RGB;
top-left contiguous scanline RGB(A) TIFF, unsigned 8/16 bit. Deep/tiled EXR,
arbitrary multipart/layer selection, tiled/planar/CMYK/oriented large TIFF and
full layered PSD/PSB rendering are outside this path. Other oversized formats
(including PNG) still use the legacy 16000-axis filter: do not claim universal
full-resolution support. HDR displays, arbitrary ICC intents, driver/device loss
and memory-pressure fallback have not passed comprehensive acceptance.

Reproducible tests:

- `large-image-oracle.py --source <file> --output <dir> --presented`: independent
  TIFF strip bytes / Python OpenEXR source values against native PNG output at
  distant 100% and 400% views. Real window capture is included.
- `image-tile-interaction.py --output <dir> [--gpu-api opengl] [--minimize-upload]`:
  every GPU page, 44 changing views (12.5%-12800%), single-pixel synthetic detail,
  cross-tile interpolation, resize, pause and no further uploads. Window capture
  does not invoke mpv screenshot redraw. Timings include capture/IPC overhead.
- `image-tile-large-interaction.py --source <EXR> --output <dir>`: cold/revisited
  distant regions and 12800% against independent original values, recording
  actual refinement latency rather than just worker completion.
- `image-tile-startup.py --source <supplied TIFF> --output <dir>`: three launches
  versus its independently exported PNG; checks complete GPU residency. PNG's
  legacy dimension cap makes this an opening-speed comparison only.
- `large-image-color.py`: all 256 grays, 16-bit ramp and independent linear P3
  reference. Direct native ICC mapping still differs by up to 12/255 on saturated
  fixture colors; this difference is recorded, not hidden by relaxed tolerances.
- `large-image-lifecycle.py`: directory peers, failed-source identity, actual-size,
  wheel requests, pause, cleanup and rapid cancellation.
- `image-stream-lifecycle.py --source <file> --output <dir> --repeat 10`: first
  visible client dimensions, repeated fresh opens, non-gray content and closing
  frames. Only test-owned processes are closed. Polling does not certify scanout.
- `image-tile-large-interaction.py --transitions --source <EXR> --output <dir>`:
  independent EXR pixels after resize, maximize/fullscreen and restoration.
- `image-resize-frames.py --output <dir>`: strict intermediate-frame square
  fiducials. Currently FAILS for whole-window presentation stretching; keep this
  failure visible rather than accepting only settled frames. See
  [transition audit](../task-records/2026-11-21-viewer-regression.md).
- `image-directory-handoff.py --source <TIFF> --output <dir> --repeat 12
  [--window-width 1095]`: real adjacent actions, transition-frame comparisons
  against independently decoded original/mip pixels, and exact settled pixels.

Build with `windows/build-large-image.ps1` (MSYS2 OpenEXR/libtiff/LittleCMS). Runtime
needs neither Python nor MSYS2/PATH. The script deploys dependencies/licenses and
SHA-256 inventory by safe executable replacement, preserving running players.
Measured results and professional-rendering design rationale are in
[the GPU cache report](../task-records/2026-11-21-viewer-regression.md).

`windows/media-source-formats.conf` is the adapter declaration, for example:

```ini
ncm=audio|ncm|NCM
# extension = category | decoder id | outer container label
```

Keys also name the canonical formats returned by `media-signatures.conf`.
The supported categories are `audio`, `video`, and `image`. They guide directory
discovery and Shell registration; the actual decoded tracks determine player
presentation (including still-image versus video and attached album artwork).
Multiple extensions may use the same decoder. The Lua and native registry
readers validate this schema. The player owner registers extensions in mpv's
actual `audio-exts`, `video-exts`, and `image-exts` lists at startup.
`windows/sync-formats.py` runs an isolated mpv configuration probe and exports
those effective lists to `media-formats.json`; it does not guess option syntax.
After adding an adapter, run that exporter and the normal registration workflow.
Use `*-exts-add=a,b,c` for configured lists; `*-exts-append=a,b,c` appends one
literal string and breaks directory discovery.

Directory discovery prefers content category hints, with extension fallback for
unknown signatures; it does not fully decode every neighboring file. Actual
playback modes, thumbnail eligibility and displayed format are determined by
content/decoded streams, not that discovery fallback. `tests/content-routing.py`
checks 31 valid renamed image/video/audio cases, four invalid inputs, image pixels,
audio artwork/spectrum, video analysis and an installed Windows PSD thumbnail.

`viewer-playlist.lua` prepares directory order at on_load priority 7, before
adapter input substitution. Native files and HTTP-backed TIFF/PSD/NCM adapters
all use `viewer-source-playlist.lua`, following `autocreate-playlist=same` or
`filter` and the effective category lists. Only direct singleton files expand;
explicit playlist origins, existing multi-item playlists and `autocreate-playlist=no`
are preserved. Native auto-discovery is disabled file-locally once this shared
path has prepared the list, preventing a second order from replacing it.

`windows/explorer-order.exe` reads the matching ordinary filesystem folder view
through IFolderView2 and SVGIO_FLAG_VIEWORDER. Thus name/date/size direction and
the visible view's file membership come from Explorer, not a guessed sort key.
Among matching windows, selection of the opened file takes precedence, followed
by window Z order. Only same-directory files in the configured media categories
are admitted. The original current entry is retained and moved to its actual
position without reopening it. No matching view, unavailable COM, or a 500 ms
helper deadline falls back to deterministic StrCmpLogicalW natural name order.
The helper changes no Shell settings and does not persist or watch Explorer.

Order is a snapshot taken when opening the directory, retained during left/right
navigation. Reopening a file adopts a newly selected Explorer sort. Search results,
virtual/library views, inactive tabs and subsequently changed Explorer sorting
are not live-synchronized. Videos default to list order; audio retains its shuffle
default, and an explicit playback-mode choice remains authoritative. Leaving
explicit shuffle restores the captured directory order. The audio UI must never
delete entries from the underlying playlist after metadata probing.

The shared context-menu checkbox **启用展平嵌套文件夹** explicitly rebuilds this
same playlist. Enabling fixes the root at the current original file's directory;
navigation into children does not change that root. Each directory emits its
files first, then its ordered child directories recursively (depth first).
`explorer-order.exe --tree <current-file>` enumerates asynchronously; `--folder`
implements disabling at the then-current file's own directory. Matching open
Explorer views supply order separately for each directory, including child
folder order. Unmatched entries/closed directories use StrCmpLogicalW natural
filename order. Unlike automatic singleton discovery, this explicit action
includes all eligible files, not only a filtered Explorer view's members.
Existing same-kind/filter category policy is retained, including mixed-media
filter configurations. Content detection and original source paths still apply.

Scanning and incremental category checks leave the old list intact until ready.
Commit clears only noncurrent entries, appends peers and moves the retained
current entry to its new index; it must never replace-load, seek, change pause,
or set playlist-pos. A generation notification reapplies shuffle to the new
scope without resetting loop/stop settings. Audio's visible queue and neighbor
prefetch consume the resulting mpv list. Menu/ModernZ shuffle controls delegate
to the same playback-policy owner. The checkbox is session-local, initially off;
opening a file outside the fixed root resets it to ordinary directory browsing.

Superseded/file-change/shutdown jobs cannot commit. Enumeration failures and a
120-second deadline retain the previous list and checkbox state. Directory
junctions/symlinks are skipped to prevent cycles/root escape; inaccessible child
directories are also skipped with a completion notice. Bounds of 10,000
directories, 100,000 files and 8 Mi UTF-16 path code units fail explicitly instead
of publishing a truncated list. The source helper performs no Shell writes.
`tests/flatten-playlist.py` verifies all media types, nested ordering, real
Explorer descending views, unchanged current ID/load count/position/camera,
audio queue, shuffle restoration and all four policies. The cancellation and
failure contracts are covered by `tests/playlist-discovery.lua`.

All media types use the `/media` seekable byte endpoint (legacy `/audio` URLs
remain readable). `media-source-reader.h` provides bounded WinHTTP range reads
for native decoders without HTTP support. The decode-health scanner wraps that
reader in a custom FFmpeg AVIO context; its evidence cache still identifies the
original source file. There is no decoded-file staging on disk. New consumers
must use resolved `input` for decoding and original `path` for identity/sidecars.
An adapter must expose a standard format that the receiving decoder supports;
this abstraction does not itself add new codecs to FFmpeg.

## NCM behavior

The selected upstream source is documented in `windows/ncmdump/UPSTREAM.md`.
Audio is decrypted directly from a read-only file, in 64 KiB transport blocks.
The XOR key stream is indexed relative to the encrypted audio payload, including
unaligned reads. No whole-song decryption or audio transcoding is performed.

MP3 gets an ID3v2.4 prefix containing the outer song title, artist, album and
picture. Original ID3 tags and audio bytes remain intact; libavformat reads
consecutive tags and retains other fields such as embedded lyrics and comments.
FLAC metadata is rebuilt in memory, merging Vorbis comments and pictures while
preserving STREAMINFO, seek tables and other metadata. Audio frame bytes remain
unchanged. Absent source metadata cannot be invented; no cover network lookup
is performed. Missing metadata/cover does not prevent audio playback.

The loopback transport implements GET, HEAD and single byte ranges, including
suffix ranges and 416 responses. It binds only 127.0.0.1 on an ephemeral port,
with a random 192-bit session token. It serves only validated adapted media,
not arbitrary file downloads. Eight workers and a bounded accepted queue serve
independent reader positions; normal UI probing/spectrum concurrency stays at
two jobs each. Read requests hold their own shared source reference. At most
eight prepared sources are cached; inactive sources expire after three seconds.
There is no whole-audio cache in the helper. mpv retains its normal demux cache.
The helper watches its parent and exits if the player/thumbnail worker dies.

Only the small startup handshake is written temporarily; the Lua owner removes
it once read and on shutdown. Native clients remove it in their destructor.
Audio bytes are never written. Existing temporary cover/gradient/spectrum image
caches keep their original behavior. File information shows NCM as the outer
container, real audio encoding separately, original file size and modification
time, and the decoder resource's size for average media bitrate. Same-name LRC
discovery uses the original NCM directory.

## Build and install

From this checkout, with MinGW g++ on PATH:

```powershell
./portable_config/windows/build-media-source.ps1
g++ -std=c++17 -municode -O2 -static -o portable_config/windows/cover-worker.exe portable_config/windows/cover-worker.cpp -lole32 -luuid -lshlwapi -lshell32 -ladvapi32 -lwindowscodecs -lbcrypt -lgdi32
g++ -std=c++17 -municode -O2 -static -I portable_config/windows/ffmpeg-headers -o portable_config/windows/decode-scan-v3.exe portable_config/windows/decode-scan.cpp -lwinhttp
python portable_config/windows/sync-formats.py
./portable_config/windows/install-media-source.ps1
```

The targeted installer adds only NCM associations/capability entries and reuses
already registered icon/thumbnail providers. Original values are saved in
`windows/media-source-shell-state.json`; `-Restore` restores values still owned
by this installation. `-RepairDefaults` uses the shared, version-pinned default
association backend for NCM. It verifies the effective Shell executable and
does not create a backup of the previous UserChoice.

## Association maintenance

`windows/media-formats.json` is the shared supported-format list (generated by
`sync-formats.py`). `shell-policy.json` specifies application identities and
icon/thumbnail handlers. Double-click the existing root `mpv-register.bat` to
repair only this list across image, video and audio categories; there are no NCM
branches. It calls `windows/repair-shell.ps1` and the native repair engine once,
then exits. The installer can also enable the resident watcher for the original
interactive user; it repairs the same format list at install time and on login.
The portable player starts the same watcher asynchronously. When its own
`mpv.exe` remains absent for five seconds, it removes the matching login Run
value and user-level registrations still pointing to that copy, then exits.
Protected Windows UserChoice entries may require a manual default-app change.

The implementation separates policy (`association-policy.h`), ordinary registry
repair (`association-registry.h`), the default-setting process
(`association-backend.h` + `set-default-associations.ps1`), and event handling.
The hash implementation is a pinned local third-party PS-SFTA script. No runtime
downloads, Explorer restart, driver disabling or UI automation are involved.
Its integrity is checked before execution; the final effective executable is
verified with `AssocQueryStringW`, not inferred from a registry write succeeding.
The current backend is verified on Windows 10 22H2 build 19045.6466; newer Windows
hash schemes need a separately tested backend update. See
`../task-records/2026-11-17-ncm-playback/ASSOCIATION-RESEARCH.md` for candidates.
`stage-association-backend.ps1` downloads a specified commit to a separate
candidate directory and checks its SHA-256 and syntax without executing it.
See `windows/third-party/ps-sfta/INTEGRATION.md` for review and promotion steps.

Build with `windows/build-association-guard.ps1` and `windows/build-shell.ps1`.
Run root `mpv-register.bat` after moving the installation or when registrations
need repair. It requests elevation for machine-level thumbnail COM registration,
removes obsolete journal-owned COM registrations, preserves an enabled login watcher,
and restores the old global notification policy only when still owned by us.
The native engine defaults to `--once`. The installer enables `--watch` for the
interactive user by default; portable launches start it without delaying playback.
If Windows refuses a protected UserChoice change, the status JSON records the
failure and the installer reports it. A newer Windows default-app hash scheme
may require selecting mpv Viewer in Windows Settings.

All application-owned generated data is inside `portable_config/cache/`:
`covers-v2/` for Shell artwork, `runtime/` for transient images/dialog results and
media-source handshakes, and `associations/` for repair status. `viewer-paths.h`
and `viewer-paths.lua` centralize storage. Failure to write here does not cause a
fallback into AppData or Temp. Existing unrelated OS caches, Windows recent-file
history and manually saved screenshots are outside this storage contract.

The entire project cache and retired AppData cache are excluded at the icon,
thumbnail and worker boundaries, including resolved junction/symlink aliases.
Internal ICOs are used directly; thumbnails decode the image in memory without
creating derivatives. `tests/portable-storage.py` exercises real Shell callbacks,
alias paths, repeated requests, worker rejection and ordinary-image generation.

## Verification

`tests/adapter-playlist.py` tests command-line opening (as Explorer does), a
mixed NCM/MP3 directory, opening each position, default shuffle, natural order,
UI previous/next, seek, automatic EOF advance, an explicit singleton M3U and
disabled auto-discovery. Earlier playback tests disabled auto-discovery and
therefore did not cover this integration boundary.

`tests/adapter-categories.py` follows it with an isolated configuration and a
test-only byte-source factory enabled by `VIEWER_SOURCE_TEST_ADAPTER`. It tests
real MP4/PNG data under synthetic video/image extensions, category isolation,
image detection, navigation, video seeking/spectrum/decode health, mixed M3U
preservation and `filter` across categories. The production executable has no
passthrough factory and the production registry never advertises these fixtures.
Keep these tests in the acceptance checks for new adapters, alongside format-
specific metadata and random-access checks.

`tests/media-source.py` uses an independent Python/cryptography reference to
compare audio payloads, concurrent arbitrary ranges, suffix/out-of-range reads,
PCM after seeking, metadata preservation, synthetic MP3/FLAC envelopes and
malformed inputs. It creates a reference MP3 only inside the test output folder.

`tests/ncm-playback.py` runs an isolated muted full-config player and verifies
original file identity, metadata, cover, same-name LRC, spectrum after seeking,
ordinary MP3 parity, rapid file changes, inner MP3/FLAC, EOF and helper cleanup.
Its `playable_ms` measures audio-parameter availability, not acoustic output
latency. `spectrum_ms` includes opening the information panel until visible
fine-resolution tiles are ready. `tests/ncm-shell.py` checks the native client
through the existing cover worker, including thumbnail visual parity and source
hash preservation (requires Pillow). Remove test audio fixtures after validation.

Reports and screenshots for the supplied sample are in
`../task-records/2026-11-17-ncm-playback/verification/`.

## Automatically installed media tools

The EXEs are not tracked by Git or Git LFS. `windows/media-tools.json` pins the
Gyan 8.1.2 full static x64 release URL, ZIP size/SHA-256 and individual EXE hashes.
The official build provider hosts the ZIP on GitHub; the download is about
254 MiB, and the two installed tools total about 462 MiB.

`scripts/viewer-dependencies.lua` checks the local files at player startup and
before the first file opens. A fast size check avoids downloading or hashing
large binaries on ordinary launches. When missing or incomplete, it launches
`windows/ensure-media-tools.ps1` asynchronously using Windows PowerShell 5.1.
The first load waits for installation, with download/verification progress.
After failure it continues basic playback, displays a retry-on-reopen message,
and skips external metadata/artwork/spectrum jobs rather than crashing scripts.

The installer uses HTTPS, validates the pinned ZIP and executable hashes,
extracts only the two programs plus LICENSE/README to a private staging folder,
and then publishes validated files under `windows/ffmpeg/`. All generated files
stay inside that ignored directory. A file lock coordinates concurrent players.
Interrupted partial downloads are cleaned by the next lock owner. Already valid
executables are preserved, including files used by another player. No Python,
7-Zip, system FFmpeg, scheduled job or global installation is required. A new
checkout needs network access for its first install; subsequent starts are offline.

`viewer-tools.lua` and the native cover worker resolve project-local paths only.
Both registration scripts ensure dependencies before registering Shell support;
Explorer callbacks themselves never download or wait for network access.
For offline provisioning, copy the verified `windows/ffmpeg/` directory or run
`ensure-media-tools.ps1 -PackagePath <official-zip>`; the same hashes are required.
Update the manifest deliberately to change versions; no floating latest URL.

`tests/portable-tools.py` verifies metadata, artwork, spectrum and the native
cover worker with PATH restricted to Windows System32. Development/test scripts
may still require their own Python/compiler/tool environment.
