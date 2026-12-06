# Windows media integration

Neighbor comparison caching now retains up to three source sessions. Native
media uses exact source blocks (48 MiB/source, 144 MiB aggregate) and three-second
packet read-ahead; TIFF/EXR reuse decoded source readers and GPU page identities.
No decoder/output conversion is bypassed. File handles are released between
byte-cache misses and after tiled decoding, allowing original-file replacement.
Rebuild `media-source.exe` and `viewer-image-worker-v4.exe` with their build scripts;
reopen existing players to use the updated pool. See `../MEDIA-SOURCES.md` for
budgets, invalidation, unsupported cases and reproducible tests.

Content routing uses `media-signatures.conf`, shared by Lua and native readers.
Renaming PNG to PSD/PSB/TIFF must not select a composite reader. Signatures only
select a reader; actual stream decoding validates thumbnail eligibility. Unknown
formats go through decoder probing. Local external analysis/thumbnail inputs
use seekable, extension-free byte URLs because FFmpeg may otherwise select an
image demuxer solely from a misleading filename, including MP3 with PNG artwork.

After upgrading, `cover-worker.exe --repair-content-cache` retires obsolete
validation/failure markers, keeping image files and notifying Shell. New success
markers contain `content-routing-v3`; entries are reprobed on demand. Full
`install-shell.ps1` runs this migration before rectangular image-icon repair.
To repair missing PSD/PSB thumbnail registration independently, run
`& ./install-shell.ps1 -ThumbnailExtensions psd,psb` in PowerShell. This requires
the installed COM provider and backs up changes; default apps/UserChoice are
unchanged. Restart existing players to load new scripts. Explorer may need a
folder refresh to request a fresh thumbnail. `tests/content-routing.py` tests
31 valid renamed files, invalid code/truncated files and the installed Windows
thumbnail API. Native Windows providers for other extensions are not universally
guaranteed to accept arbitrary filename/content mismatches.

Large EXR/TIFF source storage uses RAM only for small pyramids (up to 512 MiB).
`image-disk-store.h` stores larger images as exact 256x256 source/mip tiles under
`../cache/image-tiles-v1`, with a 128 MiB CPU LRU and 32 GiB disk quota. Initial
construction needs time and disk space; warm opens reuse finished caches. See
`../MEDIA-SOURCES.md` for storage, precision, eviction and failure handling.

`tests/image-disk-cache.py` builds and tests production storage in an isolated
cache: bit-exact HALF/FLOAT RGB/RGBA mips, odd dimensions, cancellation, source
failure, truncation, active-reader protection and quota eviction.
`tests/image-cache-memory.py --source <image.exr> --output <report-directory>`
limits its own worker to 512 MiB Windows commit and touches 40 distant regions.
`tests/image-tile-large-interaction.py --source <image.exr> --output <report-directory>`
checks actual presented pixels against independent source samples at 100% and
12800%. A warm application cache does not imply cold OS disk caching.

The supplied `A1-P0-SVG.zip` vectors are preserved in `../icons/`. Each is
independently rasterized at 16, 20, 24, 32, 40, 48, 64, 96, 128, 192 and 256 px.
ICO uses DIB entries below 256 px for Windows extraction compatibility and PNG
at 256 px. `node ../icons/build-icons.cjs` requires `sharp`.

`media-shell-v10.dll` supplies per-file content icons and media thumbnails.
An uncached icon request immediately returns the supplied category icon and
queues the file for `cover-worker.exe`. The worker publishes an atomic PNG/ICO
pair. Each source has a stable, real `<hash>.shell.ico` path, initially containing
the category icon. After replacing it atomically, the worker uses `SHUpdateImageW`
to invalidate that exact system image-list entry, then sends `SHCNE_UPDATEITEM`
for the file and up to eight parent directories. UPDATEITEM alone did not refresh
cached small icons in actual Explorer windows. Source edits change the hash.
No media decoding or wait for decoding occurs inside an icon callback.

Image content icons preserve rectangular image bounds and source alpha at all
10 ICO sizes, including PSD/PSB. Only video/audio icons receive decorative
rounding. Previously the universal 16%-radius mask cropped image corners when
Explorer displayed the per-file ICO instead of a native thumbnail. PNG previews
and the thumbnail provider never applied that mask.
After upgrading `cover-worker.exe`, run `cover-worker.exe --repair-image-icons`
(also run by `install-shell.ps1`). It rebuilds validated image ICOs from cached
PNG previews, atomically replaces both ICO paths under the per-file worker lock,
and notifies Shell to refresh image lists. It does not read original media,
delete Windows thumbnail databases, or change default applications.
`tests/image-icon-corners.py` verifies all ICO sizes, source transparency, PSD,
PSB, PNG and TIFF generation, and repeatable legacy cache migration.

Opening a successfully decoded local video now also runs
`viewer-folder-preview.lua` -> `cover-worker --refresh-video-folders`.
`folder-preview.h` uses Windows `IThumbnailCache` with `WTS_FORCEEXTRACTION`:
first the video's thumbnail, then its containing folder, then that folder's
parent. Merely notifying a parent can leave a previously composed folder cover
in Windows' cache. Actual cache extraction is isolated in killable subprocesses
(35 seconds for the video provider, 10 seconds for each folder); the player does
not wait. One job runs per player, pending requests in the same folder coalesce,
and the queue is capped at 16. Closing the player cancels pending work.

This is triggered by `file-loaded` and decoded moving-video tracks, not a file
extension or Explorer browsing. Images, album-art audio and URLs do not trigger
it. Drive roots and explicit desktop.ini artwork are preserved. Folder selection
and composition remain Windows' policy; an upper folder can display a generic
child-folder glyph instead of recursively embedding a movie frame. No directory
content, default application, global cache database, Explorer process or startup
registration is changed. `user-data/viewer/folder-preview` reports result counts.
See `tests/video-folder-preview.py` and the [pixel report](../../task-records/2026-11-21-viewer-regression.md).

The cache is `portable_config/cache/covers-v2` inside this installation. It is maintained near a
512 MiB limit, with oldest generated entries removed during maintenance. Failed
extractions are negatively cached for five minutes (source edits retry at once).
One on-demand queue worker and at most two concurrent extraction jobs bound CPU
load. Cache accounting includes both content ICOs and the stable Shell ICOs,
including category-only files without embedded artwork.

Build (MinGW x64):

```
./build-shell.ps1
./build-association-guard.ps1
./build-explorer-order.ps1
```

`explorer-order.exe` is a read-only, short-lived COM client used when opening a
directory playlist. It enumerates the matching Explorer view in its current
visible order, including descending/date sorts. It has no registration or
background service. The player bounds the query to 500 ms and falls back to
Windows natural name sorting. Build it with `build-explorer-order.ps1`; its
source and test-only Explorer driver are independent of the Shell thumbnail DLL.

Run `python sync-formats.py` after changing mpv's configured extensions. Then run
root `mpv-register.bat` (the single maintained repair entry). It repairs supported
defaults, adds
Open With entries and application capabilities, and configures per-extension
icons/thumbnail providers. COM registration in HKLM requires administrator
rights. The recovery adapter requests IInitializeWithItem/File and uses
DisableProcessIsolation for that small adapter: Windows' IStream::Stat only
provides a basename, which is insufficient for seeking the original video.
The adapter passes the full path to external helpers with timeouts and process
jobs. Source-media decoders run there, not in Explorer. Only cached, generated
PNGs are decoded by the adapter. Native raster/SVG providers remain unchanged.
Virtual items without a filesystem path are outside this recovery adapter's
scope. Do not move this folder without rerunning installation.

`install-shell.ps1 -SmallIconsOnly` repairs just the icon COM registration and
IconHandler associations, without changing default applications or thumbnail
providers. Handlers are registered on supported extensions and their
SystemFileAssociations keys as well as mpv ProgIDs. This covers files whose
UserChoice still names another application (verified with JFIF and FLAC).
Registration requires administrator rights; both COM registry hives are set.
Both active providers are in v10; the repair entry removes obsolete owned COM
registrations without trying to unload old DLLs from Explorer.

Verification: `tests/shell-small-covers.py` requests cold files through the real
Shell association, waits for the background queue without prewarming, and
compares SHGetFileInfo small-icon pixels with the actual covers for PNG, JFIF,
MP4, MP3 and FLAC. `tests/shell-covers.py` also checks audio-only MP4 type,
album cover pixels and nested-folder thumbnails. Actual Explorer details/list/
16-pixel small-icon screenshots and the cold-to-ready transition are archived in
`task-records/2026-11-17-explorer-small-covers/verification/`.

All format capabilities now advertise the existing `io.mpv.file` ProgID. Legacy
category ProgIDs keep their commands and handlers for any already chosen defaults
but are removed from duplicate Open With advertising. Setup and portable bootstrap
acquire the computer-wide Explorer `NoNewAppAlert` policy. A machine-owned record
preserves its original type and value across installations. Uninstall releases
one installation. The scheduled cleanup also detects a missing portable player
and restores the original policy once the last installation is gone.
The default-setting wrapper preserves those flags around upstream calls. A Windows
ShellExecute test opens JPG/PNG directly in mpv before and after registration,
and the JPG UserChoice/Hash remains unchanged.

Original registry values are recorded in local `shell-state.json` before writes.
`install-shell.ps1 -Restore` restores only values still matching this installation.
The optional `-RepairDefaultsFor jfif` calls the shared, pinned PS-SFTA backend
and verifies the actual Shell executable. Previous UserChoice values are not
backed up. Root `mpv-register.bat` runs repair once and preserves an enabled
watcher. The installer enables login association maintenance for the original
interactive user by default, after elevated Shell registration. Setup reports
failed default-app verification; see `../cache/associations/association-status.json`.
Portable launches also bootstrap the current-user watcher after playback starts.
The watcher removes its matching Run value and owned user-level associations
when that copy's `mpv.exe` remains absent, and stops without touching other files.
Windows may reject protected UserChoice changes, especially on versions not
verified by the pinned backend.
Policy, registry maintenance and third-party hash logic are separate modules.
See [media sources and association maintenance](../MEDIA-SOURCES.md) for the
contract, status paths, failure handling and verified Windows version.

## Player overhaul integration

The active small-icon adapter is `media-shell-v10.dll`, CLSID
`{4B7D7498-6034-44AC-A25B-2611E953BC74}`. The same DLL provides thumbnails,
CLSID `{ADC48BB8-4AC5-40A2-B84D-132DC3E4B457}`.
New class identities avoid requiring
Explorer to unload a previously cached class. Do not delete older loaded DLLs.
Content keys use `internal-content-v5` and hash the first 4096 source bytes in
addition to file metadata. Cached `.kind` records reflect actual
streams, including audio-only MP4. Audio/video thumbnail badges use the supplied
category vectors; `TypeOverlay` suppresses the previous Windows application badge.
Parent notifications refresh nested-folder views; Windows still chooses whether
a folder previews its immediate children, rather than recursively finding media.

`viewer-window-style-v5.dll` uses DWM corners on Windows 11. Windows 10 uses a
rounded window region and a transparent, nonactivating Gaussian shadow window.
The shadow moves synchronously with window position messages without regenerating
its pixels. Its inner cutout follows the owner's rounded outline. It recreates
its surface on size/DPI changes, hides when minimized/fullscreen, and releases
GDI objects on destruction. A DPI-scaled 16-logical-pixel corner hit zone keeps
diagonal resizing reachable inside the rounded region; fullscreen/maximized
windows skip this override. Previous DLLs may remain loaded by already-open
players; newly launched players use v4.

```
gcc -shared -O2 -static -o viewer-window-style-v5.dll viewer-window-style.c -ldwmapi -lgdi32 -luser32
g++ -std=c++17 -municode -O2 -static -I ffmpeg-headers -o decode-scan-v3.exe decode-scan.cpp -lwinhttp
```

`decode-scan-v3.exe` loads the bundled Icaros FFmpeg 8 DLLs and checks their ABI
major versions. Official public-header provenance and license are retained in
`ffmpeg-headers/`. A low-priority, two-thread decoder records damaged-frame
flags, corrupt packets and decode failures with media-relative timestamps.
JSONL evidence is retained under `../cache/decode-health`; the UI aggregates it
into 16384 time bins on the actual seek track, below its handle. Colors interpolate
transparent → yellow → red → magenta (#DF00FF). This severity mapping is an application policy,
not a codec-independent measurement of the percentage of corrupted pixels.
Unknown/unreadable/zero-frame results are not reported as healthy. Damage that a
decoder conceals without reporting flags cannot be inferred from these records.

Each player scans to a unique temporary path and publishes completed evidence
atomically. Cache signatures include path, size, modification time and version.
Completed entries are pruned toward 256 MiB / 128 files when publishing a scan;
one active large scan can exceed that target. Files without a local path are not
scanned. Switching files cancels the previous helper. The scan may take substantial
time for long or complex video; playback does not wait for it.

The v3 helper accepts input/output, optional total duration, or start/length and
optional total duration. Seeking starts at
most one additional local scan (five seconds before to fifteen seconds after
the playhead), while the background scan continues. Actual coverage intervals
are merged; already covered seeks reuse results. Cache signatures use health-v8.
Tooltip text lists reported error types only when present. Loaded, unchecked
intervals are hatched; loaded, checked intervals have a faint track. Unloaded
intervals have a lighter translucent gray track. Playback progress and known damage
remain visible independently of that cache. Completed inspection means only
that the decoder has finished checking, not that every possible defect is known.

Decoded frames and packet durations now also detect missing-frame timestamp
intervals (mask 128). Explicit long VFR frame durations are respected. The total
duration from the player prevents a shorter video stream from hiding a missing
tail when audio continues. Leading, middle and trailing holes are recorded;
an unavailable/zero-frame decode is never called healthy. Gap detection needs
usable timestamps/durations; malformed timelines remain a limitation.

`viewer-recovery.lua` enables file-local tolerant video/audio decoding and output
of corrupt-but-decodable video. Only files with detected video holes receive an
FPS filter at their reported frame rate; it gives the actual media timeline
frames at otherwise missing timestamps, with leading/tail padding as needed.
The UI shows a dark-red (#600000) damaged-media placeholder only within confirmed holes,
while decodable partial pictures remain visible. The seekbar uses this path to
seek into holes; valid audio continues and missing audio is left to mpv's silence
handling. Filters and seek policy are removed/restored on file changes. A
zero-picture file with playable audio uses the audio clock and dark-red placeholder.
If no video frame and no playable audio can be produced at all, no usable playback
clock is guaranteed. Container/codec initialization failures are not bypassed.
No reliable per-pixel corruption mask is exposed by these decoders, so partial
frames cannot safely have only their damaged pixels blacked out. This is recovery
of available data, not reconstruction of information absent from the file.

Audio spectrum tiles also collect per-column RMS from FFmpeg astats, using the
same decode and timestamps. The audio information panel renders a downward dBFS
track below the spectrum: digital silence at the top, 0 dBFS at the bottom, with
a finite visual floor of -90 dBFS. This measures decoded signal levels before
the player's volume/EQ; it is not loudspeaker output or LUFS. Both tracks share
the same window, bounded tile cache and zoom. Audio and video both call the same
complete two-track renderer (`viewer-audio-art.spectrum`), including internal
frequency/dBFS labels. Legends use a separate 11-logical-pixel semibold GDI mask;
each pixel chooses black or white by relative luminance and contrast, including
white over dark purple/blue. Time-range labels are 12 logical pixels, outside the
chart at its top left/right, within a single compact row. Shared layout calculates
the metadata viewport from that row, avoiding duplicate reserved blank space.
The RMS gradient is #E254E0 at the top and #FCE994 at the bottom. A 3-logical-pixel
playhead spans both plots. A continuous 45-degree gray hatch covers absent data
and digital silence across both plots; quiet finite samples are still data.
Files with no selected audio track do not start spectrum decode subprocesses.
The selected embedded audio stream is used when its FFmpeg index is available.
Analysis resolution follows the chart's physical pixel width and frequency-plot
height. The RMS hop is an integer number of source samples no larger than one
display pixel's time interval. Each resolution uses a file-origin sample grid;
zoom/resize requests new FFmpeg analysis rather than stretching a fixed 32-column
per-second result. Decoded coarse tiles remain visible until finer coverage is
ready, then the current viewport's grid takes precedence over all fallback
resolutions (including finer cached tiles after zooming out). Temporal intervals
have one owner before drawing. RMS uses energy integrated over each complete
output-pixel time interval, so dense cached samples cannot alias into flashing
single-point readings. Spectrum images use filtered fractional translation with
mirrored edge texels and disjoint clipping, avoiding nearest-neighbor flicker,
overlapping layers and dark tile seams. Both plots are first rasterized on a
file-origin pixel grid; fractional playback motion linearly translates that
fixed raster instead of recalculating RMS/logarithmic heights and cubic filtering
at every subpixel phase. Labels and the playhead are drawn afterward and stay
sharp. At most two jobs and 24 completed tiles are retained, with local
prefetch and cancellation of obsolete resolutions. `spectrum-resolution.lua`
checks new RMS values against original PCM and validates a doubled pixel width;
`spectrum-resolution.py` exercises both audio and video views.
`spectrum-motion.py` compares 48 actual raster frames across roundtrips at three
zoom levels and checks one-pixel translations. `spectrum-sampling.lua` verifies
energy averaging over 64 subpixel phases and non-overlapping fallback coverage.
Motion tests also check quarter-pixel translations against the two integer
raster endpoints; differences must stay within one color quantization level.

Lyrics parsing lives in `viewer-lyrics.lua`. Serialized JSON service metadata,
including truncated object lines, is filtered before timed/plain lyrics enter
either the lyrics panel or the compact current-line display.

Lyrics ON/OFF SVGs and ASS geometry share `../icons/build-lyrics-icons.py`.
Chinese OSC strings live in `../script-opts/modernz-locale.json`; the configured
language is zh. Volume has its existing dedicated popup without another tooltip.

Shared playback policy is in `../scripts/viewer-playback.lua`, with a default of
shuffle and a four-state cycle: list, shuffle, single, stop. Stop holds the current
playlist item at EOF. Both players draw the paths generated by
`python ../icons/build-playback-icons.py`; SVG sources and ASS paths share geometry.
The responsive video layout keeps left, center and right anchors independently.
Priority changes visibility only; it does not center the entire button row.

The four logical text sizes are 16, 20, 26 and 36 before DPI scaling. Background
contrast uses a low-rate luminance grid and eased soft halos; it is an estimate
over each text neighborhood, not a per-glyph pixel guarantee. Identical or paused
samples do not repeatedly restart the transition.

Focused overhaul regressions are in `../tests/`: `audio-spectrum.py`,
`audio-performance.py`, `window-corners.py`, `window-shadow.py`,
`decode-health.py`, `decode-health-reader.lua`, `decode-health-overlay.py`,
`menu-relocation.py`, `video-control-layout.py`, `control-tooltips.py`,
`resize-edges.py`, and `image-zoom-window.py`. Python probes launch and close only
their own player. Run generated media fixtures before dependent UI probes; see
the persistent task record for the completed runs and limitations.

## Thumbnail providers

Common raster images retain the built-in Windows provider. Other media uses
the recovery adapter, with Icaros 3.3.6 as its first extraction path:

- https://github.com/Xanashi/Icaros/releases/tag/v3.3.6
- ZIP SHA-256: `18854b445420e7167b5f54696009c9ffbc0e7917da9d9a686eac71ea3c81d47a`
- Unmodified distribution and licenses: `Icaros-3.3.6/`.
- Black/white frame detection and embedded cover-art extraction are enabled.
- No cover in a plain audio file is an expected fallback, not a decode failure.

Recovery tries cached content, native/WIC/Icaros, FFmpeg with tolerant decoding
at 10%, the beginning, 50% and 90%, and finally this mpv's software decoder if
no frame was recovered. Black/flat video frames trigger alternate positions,
but a valid black frame is retained if that is all the file contains. Embedded
art is supported. mpv's external cover-art, external audio, subtitle discovery
and automatic playlists are disabled so unrelated sidecars cannot be mistaken
for internal content. Each subprocess has a bounded timeout; no successful
decode is guaranteed for encrypted files, missing critical metadata or files
with no decodable frame. FFmpeg/ffprobe are bundled under `ffmpeg/bin/`; runtime consumers use these local executables directly.
Taskbar retries also use this worker when live captures remain black/missing,
without seeking or changing playback in the user's player.

SVG thumbnails use the official resvg Explorer extension 0.50.0:

- https://github.com/linebender/resvg/releases/tag/v0.50.0
- Installer SHA-256: `1aeb6edfd4a488a97c872f2f920176d9f219693b5a1f6f316f18634bf67080aa`
- Local installation: `resvg-shell/`, with MIT/Apache licenses and uninstaller.
- To remove it, use its uninstaller, then restore this integration's registry
  values. The provider installer also owns its Windows uninstall registration.

This mpv binary advertises SVG but lacks the SVG decoder. `viewer-svg.lua`
uses the upstream resvg 0.50.0 CLI (`resvg-0.50/resvg.exe`) through a deferred
load hook, preserves the source filename/playlist and opens a temporary PNG
stream fitted within 4096×4096. Conversion has a 10-second timeout and temporary
files are removed on end-file/shutdown. This is a rasterized viewing fallback,
not unlimited-resolution vector zoom.

- CLI ZIP SHA-256: `e4817e40ac63d3eb5c9e5762526cf6cc91f0cc108de38cd09dd60be765184efd`

## Verification

`../tests/media-compatibility.py` decodes generated compression/format variants
and calls `IShellItemImageFactory` with `SIIGBF_THUMBNAILONLY`. Its C++ helper also
extracts actual small Explorer icons, so a fallback cannot pass as a thumbnail.
`../tests/taskbar-icons.py` opens an isolated full-config player and checks image,
video, audio and SVG icon states across file changes. Results are in
`../cache/media-compatibility/`; the retained summary is `compatibility-report.json`.

The 38-fixture run includes JPEG quality 10/85/100, progressive JFIF, CMYK JPEG,
PNG palette/alpha/16-bit, TIFF, JPEG 2000, AVIF, QOI, SVG, AVI with three codecs,
RealMedia RV20 in `.rmvb`, H.264, 10-bit HEVC, VP9, WMV and audio with/without art.
All decode; all 35 files containing visual content produce Windows thumbnails.
`../tests/cover-recovery.py` additionally verifies cold/warm icons, source-edit
invalidation, forced native-provider failure, long black openings, all-black
video, a genuinely truncated transport stream, and negative caching for invalid
media. `../tests/shell-open-probe.cpp` exercises the normal Windows open verb.
`cover-recovery-report.json` retains the measured results. The full taskbar test
also verifies background cover recovery at unchanged playback position.
This is not a test of every codec combination, RV40 variant, encrypted or damaged
file, HEIC variant, or every large-file size. Registered extensions are candidates;
decodability depends on the file's actual encoding. Protected `.jfif` default-app
selection is separately reported and still requires the user's Windows choice.

## Taskbar media groups

`viewer-taskbar-group.cpp` sets per-window `System.AppUserModel.ID` and relaunch
metadata through `SHGetPropertyStoreForWindow`. Actual decoded video, audio and
image files use the `mpv.Viewer.Video`, `mpv.Viewer.Audio` and `mpv.Viewer.Image`
families. Group IDs stay stable across file changes.
`taskbar-thumbnail.lua` updates the identity when the media kind changes.
The Shell loads combined icons from resources 101–103 in `viewer-taskbar-group-v3.dll`.
The installer and portable location bootstrap repair stale UMV implicit shortcuts
that still point to a previous installation. Individual windows retain the file cover.
Windows' existing combine preference is respected, without registry changes.
The oldest group member aggregates real filenames from private window properties
every 750 ms and fits the label to the taskbar's accessible button width, retaining
the trailing “等”. Other members use that shared caption. Width changes must settle
for 1.8 seconds to avoid feedback from Explorer's regrouping animations. Content
icons are not recaptured. See [Microsoft's group icon property documentation](https://learn.microsoft.com/en-us/windows/win32/properties/props-system-appusermodel-relaunchiconresource).

Build `viewer-taskbar-group-v3.dll` with `./build-taskbar-group.ps1` (MinGW-w64). The DLL links its
runtime statically and depends only on Windows system DLLs. Rebuild group assets
with `node ../icons/build-icons.cjs groups` and `NODE_PATH` pointing to `sharp`.
Each of the 11 icon sizes is rasterized directly from the supplied SVG.
`../tests/taskbar-groups.py` checks real Shell properties, preserves individual
cover icons and captures expanded/combined groups without changing preferences.
Pass `--names` to test actual Chinese filenames, multi-window caption updates,
available-width fitting, and the visible taskbar names through accessibility.

Corner seam fix (v5): the Windows 10 shadow mask underlaps the opaque owner by two physical pixels, avoiding a bright desktop gap between the GDI region and the analytical shadow contour. `tests/window-corner-seam.c` compares actual GDI clipping against shadow alpha at all four corners and three sizes (previous mask: 120 light edge pixels; v5: 0 out of 228 checked). Audio/image/video clipping, resizing and fullscreen restoration pass the shared window tests.

FFmpeg/ffprobe live in `ffmpeg/bin/` (Gyan 8.1.2 static x64). The portable ZIP includes the verified binaries and their license/README. The setup EXE includes UMV and the other required local runtime files, and prepares FFmpeg/ffprobe in the installation wizard. Setup checks the archive and executable SHA-256 values before installing the binaries. The player can open media immediately. These downloads are ignored by Git. No Git LFS is required. See `../MEDIA-SOURCES.md` for the portable tool contract and test.
