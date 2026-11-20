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

## Reproduction entry points

Use the original media as explicit test inputs; source files are not bundled.
Python tests require their documented libraries (including Pillow/numpy).

- `image-canvas-color.py`, `image-window-fit.py`, `image-zoom.lua`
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
