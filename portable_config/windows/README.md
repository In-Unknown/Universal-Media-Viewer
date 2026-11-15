# Windows media integration

The supplied `A1-P0-SVG.zip` vectors are preserved in `../icons/`. Each is
independently rasterized at 16, 20, 24, 32, 40, 48, 64, 96, 128, 192 and 256 px.
ICO uses DIB entries below 256 px for Windows extraction compatibility and PNG
at 256 px. `node ../icons/build-icons.cjs` requires `sharp`.

`media-shell-v4.dll` supplies per-file content icons in small/list/details views.
An uncached icon request immediately returns the supplied category icon and
queues the file for `cover-worker.exe`. The worker publishes an atomic PNG/ICO
pair and sends `SHCNE_UPDATEITEM` for that file only. The icon location includes
the source path/size/mtime hash and pending/ready state; different files cannot
share a category-wide icon cache entry. Source edits invalidate the content.
No media decoding or wait for decoding occurs inside an icon callback.

The cache is `%LOCALAPPDATA%\mpv-viewer\covers-v2`. It is maintained near a
512 MiB limit, with oldest generated entries removed during maintenance. Failed
extractions are negatively cached for five minutes (source edits retry at once).
One on-demand queue worker and at most two concurrent extraction jobs bound CPU
load. Cached small-icon callbacks measured 0.56 ms and cold queuing 2.51 ms on
the local fixture; these are callback times, not full-folder benchmark promises.

Build (MinGW x64):

```
g++ -shared -O2 -static -o media-shell-v4.dll media-icon.cpp -lole32 -luuid -lshlwapi -lshell32 -ladvapi32 -lwindowscodecs -lbcrypt -lgdi32
g++ -municode -O2 -static -o cover-worker.exe cover-worker.cpp -lole32 -luuid -lshlwapi -lshell32 -ladvapi32 -lwindowscodecs -lbcrypt -lgdi32
```

Run `python sync-formats.py` after changing mpv's configured extensions. Then run
`install-shell.ps1` in PowerShell. It preserves unrelated app defaults, adds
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

All format capabilities now advertise the existing `io.mpv.file` ProgID. Legacy
category ProgIDs keep their commands and handlers for any already chosen defaults
but are removed from duplicate Open With advertising. The per-user Windows
`NoNewAppAlert` policy suppresses new-application notifications; mpv's per-format
association toasts are acknowledged. This does not disable UserChoice protection
or invent default choices for formats the user has never selected. A Windows
ShellExecute test opens JPG/PNG directly in mpv before and after registration,
and the JPG UserChoice/Hash remains unchanged.

Original registry values are recorded in local `shell-state.json` before writes.
`install-shell.ps1 -Restore` restores only values still matching this installation.
The optional `-RepairDefaultsFor jfif` backs up the old choice before attempting
normal removal. If Windows denies it, choose **Open with → Choose another app →
mpv → Always use this app**. Registering a ProgID does not override a protected
UserChoice, and the installer does not fabricate association hashes or alter
that protection. Old `.reg` files are reference backups; reimporting a protected
choice may not restore its hash validity.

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
with no decodable frame. FFmpeg/ffprobe paths are recorded at installation.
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
