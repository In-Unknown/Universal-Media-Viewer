# Media source contract

All features distinguish source identity from decoder input:

* `path`: the original local file (or original remote resource). Use for display,
  file size/mtime, Explorer actions, playlist identity, fingerprints and sidecars.
* `input`: a seekable standard media resource. Use for mpv, ffprobe, FFmpeg and
  other decoders. Never infer a local filename from this value or write to it.

Lua consumers load `script-modules/viewer-media-source.lua`. `path(value)`
normalizes local paths, `prepare(path, callback)` resolves decoder input
asynchronously, and `input(path)` returns an already prepared input (or nil).
Normal formats return the original path and do not start a service. Audio items
carry both `path` and `input`. New decoding features must use this contract;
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
`openSource`, and declare its extensions. Production factories reject undeclared
extensions and unknown decoder ids. Playback, artwork, spectrum and information
presentation do not add format-specific branches.

## Categories and directory playlists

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

### Resident EXR/TIFF image pyramid and GPU pages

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
During a file change, stop the old producer but retain its shader, source color
declaration and geometry until on_preloaded replaces the shader list atomically.
Retained shader files stay on disk until detached. Packets include a source
instance token split into three exactly representable integers; a previous file's
last packet cannot initialize the new GPU cache. See [handoff regression](../task-records/2026-11-21-viewer-regression.md).

The worker reads TIFF's saved first merged image through its compact IFD adapter,
skipping private layer data. The supplied 3.34 GB TIFF contains only 44.8 MB of
RGB merged pixels (790x18901). Untagged RGB8/16 uses an exact sRGB decoding LUT;
embedded ICC still uses LittleCMS. Known sRGB/P3/Adobe RGB/Rec.2020 matrix profiles
retain their gamut; other ICC uses a Rec.2020 working space. Invalid ICC errors.
Associated alpha is unpremultiplied for input conversion and premultiplied for
filtering. OpenEXR uses up to 12 decoder threads and 256-row batches. The supplied
RGB HALF EXR is stored as native packed HALF without expanding to float32; EXR
with other channel types/chromaticities uses transformed float32.

Full original pixels and a 2x area-average mip pyramid remain in RAM for the
current image. Filtering is linear and premultiplied. This is not a reduced
replacement source: level 0 contains every source pixel. The 64K RGB HALF source
uses 12 GiB plus about 4 GiB of mips. TIFF uses about 228 MiB. Allocation rejects
caches larger than half total RAM or 70% of currently available RAM, explicitly;
a bounded scratch-file fallback is not implemented. No 16 GiB cache is silently
written to disk. The older disk-ROI implementation remains for historical source
reference but is not selected by the production script.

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

Allocation retains the physical RAM budget and retries transient physical/commit
shortages for at most two seconds. Errors remain visible instead of disappearing
into a gray canvas. Final decode_ms belongs to viewport status, not the early
ready message. On quit retain the last renderer/geometry until VO teardown;
file-local geometry restoration would otherwise reshape the last visible frame.

The tile path now publishes a `preview` phase before full EXR decoding. Its
bounded float overview shares the exact image's coordinate and color pipeline;
it cannot replace level-0 detail. Cold previews sample scanlines, while subsequent
opens reuse the exact reduced image saved after full decoding. Cache records in
`cache/image-previews-v1` are at most 512x512 RGBA float, atomically published
under a per-source lock and trimmed to 256 MiB. They are separate from the
resident full-resolution RAM pyramid. The source worker also exposes
`--preview source output.png` for the content-validated Shell cover pipeline.
Only that PNG export applies an SDR sRGB output transform. Taskbar icons for
tiled sources request this source cover rather than capturing the loading window.
See `tests/image-previews.py` for actual presented-window, installed-HICON and
Windows Shell pixel verification; application-cache-cold is not disk-cache-cold.

Press **1** / **原始大小（1:1）** for one source pixel per display pixel. The ceiling
is at least 12800% of original pixels, including 64K sources. Original-coordinate
sampling has no fixed 4096x2560 ROI resolution cap. Copy-visible/save-window
behavior is unchanged; copying the original file preserves all original data.
Switch/close aborts the worker and restores file-local transport state.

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

mpv's native directory discovery cannot use an adapted HTTP decoder address.
`viewer-source-playlist.lua` discovers siblings using the original local path
before input substitution, following `autocreate-playlist=same` or `filter` and
the effective category lists. It expands only a direct singleton file; explicit
playlist origins, existing multi-item playlists and `autocreate-playlist=no`
are preserved. Windows natural sorting and the original current entry are
retained, then normal shuffle/loop/UI navigation policies apply. The audio UI
must never delete entries from the underlying playlist after metadata probing.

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
then exits. There is no installed login startup or resident association watcher.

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
removes obsolete journal-owned COM registrations and the former login startup,
and restores the old global notification policy only when still owned by us.
The native engine defaults to `--once`; legacy `--watch` remains available only
for explicitly invoked diagnostics. The normal repair does not enable it.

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
