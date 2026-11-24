# Image packet handoff regression — 2026-11-23

## Symptom and cause

Switching from `starmap_2020_64k.exr` to
`icon_palette_comparison_full_preview.png` briefly exposed folded blocks; both
settled images were correct. The VO retained the outgoing 1024×1025 float
transport atlas while `on_preloaded` replaced its reconstruction shader with the
ordinary image transform. That hook is not a rendered-frame boundary. Updating
the shader list in one operation does not synchronize it to decoded frames.

## Change

- `viewer-image-stream.lua` generates an immutable hybrid from the tile and native
  templates. Native and tile cameras have distinct uniform namespaces. Up to
  four renderer files are retained; eviction excludes live source owners and
  the installed renderer. Shutdown removes generated files.
- `viewer-image-tiles.glsl` reconstructs into `VIEWER_TILED`, preserving original
  MAIN for frame identification. Uploads still validate source-instance tokens.
- `viewer-image-transform.glsl` identifies transport input by its actual GPU
  dimensions and signature. In a hybrid it selects reconstructed pixels;
  standalone it rejects packets. PREOUTPUT skips duplicate native coverage for
  tile output. Ordinary pictures retain their existing color conversion.
- `viewer-image-view.lua` retains the hybrid across tile → native handoff and
  keeps the outgoing camera separate. Fully leaving image mode resets the shader
  reference, so a later image cannot reuse an evicted generated file.

The paths must be in the same shader file: libplacebo SAVE/BIND intermediates are
local to a hook object. Affine footprints are computed analytically rather than
using derivatives dependent on UAV loads, which D3D11 rejects. No timer, separate
mask, exposure adjustment or ICC disabling is used as the fix.

## Reproduction and acceptance

All player sessions are isolated. Presented pixels are read through
`window_capture.capture_client` (PrintWindow), not mpv's software screenshot.

`portable_config/tests/image-packet-handoff.py` adds a test-only priority-80
`on_preloaded` hold of 1.2 seconds, making the outgoing-frame interval observable.
`--legacy-handoff` restores the early native-shader replacement only inside the
test process: errors across eight held samples were
`[0, 0, 254, 254, 254, 254, 254, 254]` (maximum RGB channel difference, 0–255).
The saved failure image visibly exposes packed image blocks.

With the fix:

- Synthetic TIFF → PNG: eight held transitions, 64 samples, maximum error **0**.
- The actual two files in `C:/D/00-Temp-Downloads/Web_Downloads`, maximized:
  eight held transitions / 64 samples, plus eight natural transitions / 18
  samples. Every sample matches the outgoing or settled incoming image; maximum
  error **0**.
- Same actual files, normal window: eight held transitions / 64 samples plus
  eight natural transitions / 76 samples; maximum error **0**.

Sampling uses a regular grid across the canvas, excluding changing chrome.
Held frames must match the outgoing picture; natural frames must match one of
the two settled pictures. The test does not use a blank frame as an accepted
intermediate state. It also checks Lua/hook errors.

`portable_config/tests/image-handoff-color.py` compares all canvas pixels before
and after a tile visit with the same saved 100% camera. Ordinary JPG, P3 ICC JPG,
PNG, alpha PNG and alpha P3 PNG all have maximum channel error **0**. The test
asserts that the hybrid is actually retained. The JPG pair uses identical JPEG
scan data; only the ICC APP2 segment differs. Local D3D11 captures measured the
canvas as `[49,49,49]` on both routes, not `#202020`; this is a route-equivalence
check, not certification of SDR output calibration.

The existing `image-canvas-color.py --gpu-api d3d11` regression also passes for
plain/P3 JPG and transparent plain/P3 PNG over five edge positions. The neighbor
cache regression checks exact returned pixels, camera reuse, eviction, modified
sources, AV resume and worker shutdown. No native helper rebuild is needed.

## Commands and limits

```powershell
python -X utf8 portable_config/tests/image-packet-handoff.py --legacy-handoff
python -X utf8 portable_config/tests/image-packet-handoff.py
python -X utf8 portable_config/tests/image-packet-handoff.py --source 'C:/D/00-Temp-Downloads/Web_Downloads/starmap_2020_64k.exr' --neighbor 'C:/D/00-Temp-Downloads/Web_Downloads/icon_palette_comparison_full_preview.png' --maximize
# Repeat the preceding command without --maximize for the normal window.
python -X utf8 portable_config/tests/image-handoff-color.py
python -X utf8 portable_config/tests/neighbor-cache.py
```

Artifacts are under ignored `portable_config/cache/runtime/packet-handoff`,
`handoff-color`, `handoff-canvas-color` and `neighbor-cache`. Existing user players
were not restarted or closed. Reopen a player to load the new scripts/shaders.

This verifies the reported packet-exposure issue on this Windows D3D11 setup.
PrintWindow polling does not capture every DWM scanout. Other GPU backends,
drivers, HDR configurations, rapid cancellation sequences and every transition
to/from video were not certified by this regression. The separate window-resize
presentation limitations in the earlier transition audit are not claimed fixed.
