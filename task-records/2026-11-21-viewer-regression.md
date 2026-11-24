# Viewer rendering and playback regression summary

This is the retained summary of the 2026-11-20/21 work. Temporary captures,
generated media, logs, probes and superseded implementation notes were removed
before committing. Reproducible tests remain in `portable_config/tests/`.

## Image canvas and source handling

- Out-of-image pixels are transparent through the photo color pipeline and
  composite onto the native canvas. ICC/HDR are not disabled and source media
  are not modified. P3-tagged JPG and the same compressed image without ICC
  matched the native canvas when zoomed/panned: OpenGL SDR #202020; the tested
  D3D11 configuration's native canvas was #313131 and the image margins matched
  it. No machine-specific correction or HDR assumption was introduced.
- Image fitting clamps extreme aspect ratios to 16:9 or 9:16, anchors wide
  images left and tall images top, and respects the requested 70%/80% desktop
  bounds. Original-pixel zoom and the 1:1 command remain available.
- TIFF reads its saved merged image rather than all Photoshop layer data.
  PSD/PSB saved-composite adapters cover RAW/RLE/ZIP variants within documented
  limits. Directory identity remains the original file, not its decoder URL.
- Content classification distinguishes TypeScript from actual images/video
  sharing the `.ts` extension. Taskbar HWND/AppID remain stable on file changes.

## Large images and transitions

The production reader is `viewer-image-worker-v4.exe`, protocol 5. It retains a
source pixel pyramid in RAM, incrementally uploads 256x256 GPU pages, and samples
them with a coherent source-coordinate camera. Original pixels serve 1:1 and
12800% zoom. Reader, preview and shader preserve the declared working gamut.

The 65536x32768 RGB HALF EXR was checked at 38 source-region/zoom observations
against independent source samples, with maximum displayed-channel error 1/255.
Independent RGB8 gray, RGB16 gray and linear-P3 TIFF references also had maximum
error 1/255. A separate direct native ICC rendering path retains a maximum 12/255
mapping difference; equivalence to every Photoshop color workflow is not claimed.

Supported TIFF composites share the same tiled path regardless of crossing the
16000-pixel boundary. Renderer/geometry/color declarations survive the old
producer's shutdown until the next preload installs the replacement atomically.
Per-worker packet tokens prevent retained old packets from initializing a new
cache. Thirty actual adjacent TIFF switches, 801 window samples, showed no
invalid handoff frames; settled images differed by at most 1/255.

Startup, early cancellation, close-tail, invalid-source identity and ordinary
image fallback were checked with owned test processes. Existing user players
were not terminated. Allocation failures remain visible and do not automatically
advance to a different image.

## Explorer, taskbar and startup previews

The shared float overview is bounded to 512x512 and a 256 MiB disk budget.
Uncached scanline EXR previews sample rows and are provisional; the full decoder
replaces the player's pages and future overview cache with exact mip pixels.
Taskbar icons use source covers, not loading-canvas screenshots. Shell PNG/ICO
export explicitly converts to SDR sRGB; player output retains color management.

On the tested 64K EXR:

| Application cache | First presented image | Full viewport ready |
|---|---:|---:|
| Cold | 3004 ms | 8514 ms |
| Warm | 744 ms | 6438 ms |

Windows filesystem caches were not purged. Installed taskbar HICON and real Shell
small-icon pixel means differed from generated ICOs by 0.00301/255 and 0.00391/255.
Two additional open/close cycles had one initial visible size and unchanged
captured close tails. Cold preview work does not reduce full-resolution decode
time; this source still needs about 16 GiB RAM and 5.3–5.5 seconds of source/mip
decoding on this machine.

## Video UI

- Opening a decoded local video asynchronously forces thumbnail extraction for
  the source, its containing folder and one parent. No Explorer watcher or
  startup registration is installed. A stale red-cover fixture updated to green
  after opening the replacement video: both requested folders refreshed in
  1315 ms; the next ancestor had zero changed pixels. Windows chooses upper
  folders' contents and may show a generic child-folder glyph. Images do not
  trigger this video-only operation; explicit desktop.ini artwork is preserved.
- First video sizing now uses native `autofit=88%x88%` before VO creation.
  Before the fix, one HWND showed 320x180 at 266.2 ms, then 3253x1830 at 361.9 ms.
  Afterward its sole visible size was 3253x1830 at 271.4 ms. Three runs each of
  landscape, portrait, SAR 2:1 and independently verified 90-degree rotation
  fixtures showed one visible size. Switching videos preserved HWND/size and
  explicit 900x600 geometry stayed intact. Autofit is retained for window lifetime
  because file-local restoration caused an end-file resize in regression testing.
- Video zoom controls suppress the native zoom OSD, including inherited keyboard
  bindings; image zoom behavior is retained.
- Seekbar availability includes data already handed to decoders. At playback
  1.966667 s the demuxer reader had advanced to 2.533333 s; treating reader-pts as
  the loaded region's start created a false dark gap. At paused 0/2/6 seconds,
  three actual rendered 34-pixel queue intervals now matched adjacent buffer
  brightness exactly. Unit cases retain true seek gaps and separate cached
  islands, and reject invalid bounds/durations.

## Follow-up: image startup and adjacent-file presentation

The reported long-image startup reproduced as a visible 262x1872 window followed
about 250 ms later by 790x1572. Native images still used delayed initial fitting;
camera teardown also restored source-dependent scaling while the previous image
was visible. Early layout initially used 100% DPI on this 200% desktop.

Image preloading now prepares final geometry, native DPI and the camera before
VO creation. Native and tiled inputs share unit native scale with aspect owned
by their shaders. The old presentation survives loading; initial fit derives
from each rendered frame. Saved EXIF rotations are normalized in decoded pixels,
so the next source's rotation does not rotate/refit the preceding frame.
Opaque and transparent images now share output-space coverage after ICC, using
GPU-local source dimensions recorded in the same render operation.

Validation on this Windows/D3D11 machine:

- `image-window-transition.py --repeat 1`: 10 startups, 203 captured frames,
  one visible size per run. The 790-wide long PNG/PSD/PSB/TIFF starts at 790x1572.
  Native-image captures match settled endpoints; TIFF's 25 progressive loading
  frames participate only in the window-size assertion.
- 16 actual left/right actions across PNG, transparent PNG, three EXIF JPEG
  rotations, PSD and PSB: 1260 captured frames, no distorted intermediate pose
  or window resize. The pixel oracle allows up to 2 code values of error and
  at most 0.2% differing canvas pixels, excluding chrome.
- The user's two real detail-page TIFFs: four adjacent switches, independent
  source-pixel reference error 0/255 in the checked interior region, no invalid
  transition samples under the mip-aware oracle.
- Wide/tall natural sizing and 70%/80% monitor caps pass. EXIF normalization,
  user rotation and image-to-video restoration pass. Four video startup cases
  plus switching and explicit geometry still pass.
- OpenGL canvas remains [32,32,32] for untagged JPEG, P3 JPEG, ordinary RGBA and
  P3 RGBA; D3D11 matches its native [49,49,49] canvas under the same test output
  conditions. Photo interiors match native controls within 1/255 and five edge
  positions within 2/255. No ICC/HDR disabling was added to production.
- Camera unit tests pass for gpu-next/gpu. Rendered zoom/rotation trajectories
  remain below 0.15 px residual in the measured cases.

Test artifacts are generated under `portable_config/cache/runtime/`, not bundled
as source. This follow-up does not resolve the separate maximize/fullscreen
presentation limitation below. Other GPUs, mixed-DPI startup and mirrored EXIF
orientations were not validated by this follow-up.

## Follow-up: Explorer directory ordering

Three independent causes were present: video opened in shuffle mode, native and
adapted media used different discovery/sort paths, and neither consulted the
actual Explorer view. The shared pre-adapter directory builder now uses a bounded
read-only Explorer order query, or Windows natural filename order when no matching
view is available. The current file keeps its identity and correct list index.
Video defaults to list mode; audio's previous shuffle default and explicit mode
choices are retained.

`tests/explorer-playlist.py` passed against newly created test-only Explorer
windows: natural fallback for PNG/PSD/TIFF and Chinese/numeric names, Explorer
name ascending/descending and modified-date descending, and video descending
with the first visible file at index 0. Real adjacent actions, shuffle opt-in and
return to captured order, explicit multi-item lists and autocreate=no passed.
`tests/adapter-playlist.py` also passed mixed NCM/MP3 opens at all three positions,
next/previous, seek, automatic EOF advance, explicit singleton and disabled
auto-discovery. No existing user Explorer window was sorted or closed.
`tests/playlist-discovery.lua` verifies the 500 ms fallback, ignored late results,
superseded-file cancellation, shutdown and explicit/disabled discovery guards.

This is an opening-time snapshot of an ordinary matching filesystem view.
Unavailable/slow Explorer queries fall back within 500 ms; virtual/search views,
inactive tabs, and later sort changes are not live-synchronized.

## Reproduction entry points

Use the original media as explicit test inputs; source files are not bundled.
Python tests require their documented libraries (including Pillow/numpy).

- `image-canvas-color.py`, `image-window-fit.py`, `image-zoom.lua`
- `image-window-transition.py`
- `explorer-playlist.py`, `playlist-discovery.lua`, `adapter-playlist.py`
- `image-composite-source.py`, `content-identity.py`, `large-image-lifecycle.py`
- `large-image-color.py`, `large-image-oracle.py`, `image-tile-interaction.py`
- `image-tile-large-interaction.py`, `image-directory-handoff.py`
- `image-stream-lifecycle.py`, `image-previews.py`
- `video-folder-preview.py`, `video-window-startup.py`
- `cache-ranges.lua`, `seekbar-cache-queue.py`

## Remaining limits

The strict `image-resize-frames.py` intermediate-frame check can still capture
whole-window stretching during maximize/fullscreen presentation. Stable image
pages and TIFF handoff are repaired, but this separate presentation issue is not
resolved. The prebuilt mpv executable was not replaced with an unverified build.

Supported large native formats remain scanline RGB(A) EXR and documented TIFF
layouts. Deep/tiled/multipart EXR, arbitrary TIFF layouts and huge PSD/PSB are not
universally supported. GPU half-float intermediates do not provide lossless
float32/16-bit export. Other GPUs, HDR screens, mixed-DPI startup, device loss,
cold disks and sustained memory pressure require further validation. Millisecond
window polling does not certify every physical display scanout frame.
