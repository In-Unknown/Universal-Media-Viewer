# Viewer maintenance

## Audio mode (2026-10-26)

Decoded tracks determine the mode in viewer-media.lua, independent of filename extension. Moving video wins over audio; attached cover art does not count as video. detect-image.lua publishes the native string user-data/viewer/mode and preserves loop settings when leaving audio. Read this property with get_property_native; string coercion of user-data includes JSON quotes.

viewer-audio.lua owns audio-only layout, lyrics, playlist/info drawer transitions, and input routing. viewer-ui.lua and ModernZ stop rendering while audio is active. Keep audio changes inside this separate scene; shared Windows operations remain in viewer-window/native. The window-fitted flag prevents any mode from overwriting an existing manual window size.

Audio modules:
- viewer-audio-theme: bounded 96 KiB content fingerprint selects a stable blended palette. Generates one 2112x1504 dithered RGB background per file; adds it as an explicitly external album-art track below OSD. This is not a full-file MD5. Restores keepaspect and subtitle visibility outside audio; normal subtitles are hidden in audio because the scene renders lyrics. No background bitmap overlay may sit above ASS controls.
- viewer-audio-record: cached vector grooves, fixed-pivot reversible tonearm, independent record phase.
- viewer-audio-window.lua / .c / .dll: audio-only native WM_SIZING and minimum-size handling, fixed 66:47 client aspect and 1056x752 logical minimum. 200% is 2112x1504. Constrained to monitor work area on smaller screens. Maximized/fullscreen are unrestricted; image/video resize freely. Build with mingw64 gcc -shared -O2 -static-libgcc -o viewer-audio-window.dll viewer-audio-window.c -luser32 -lm. Native callback stays pinned for process lifetime and never calls Lua.
- viewer-audio-playback: sequential, list repeat, single repeat, and shuffle; restores ordering on exit.
- viewer-audio-library: bounded asynchronous ffprobe and embedded covers. No recursion, network lookup, or per-frame decoding.
- viewer-audio-spectrum: rolling current-time ±15-second view from asynchronous 15-second FFmpeg tiles. Two decoder jobs maximum, nearby tiles prefetched and distant tiles released; closing the information panel cancels pending jobs. Draw crops cached tiles at up to 30 Hz, freezes when paused, and follows seeks. Time outside the file is blank. Frequency range uses half the analyzed sample rate (up to 24 kHz).
- viewer-audio-art: GDI+ BGRA covers and spectrum, clipped against ASS menus/drawers; removes unused thumbnails each frame and caches unchanged surfaces. ID 46 owns one slim premultiplied progress surface so the unplayed/played tracks share precisely the same vertical bounds. Keep this surface across scene refreshes. Never remove/re-add spectrum ID 45 during a normal frame.
- viewer-audio-info: file facts and album tags with shared selectable text.
- viewer-audio-quality / viewer-audio-quality-view: Chinese parameter-based tier and a compact white panel rising above the quality button. Shows actual kHz, source bit depth when present, kbps, channels and codec. Missing source bit depth stays unknown, never the decoder's float format. This panel does not invoke the file-information drawer. Audio Vivid requires a matching codec.
- viewer-audio-eq / viewer-audio-eq-view: ten-band DSP versus presentation; the labeled filter is removed outside audio. Only explicit Save persists settings.

Cleanup contract: leaving audio removes overlays, bindings, native buffers, and its filter. Async results use generation guards. Minimized windows skip drawing. Empty track lists during teardown must not cause false video mode.

Audio rendering: the 60 Hz timer updates playback-time-derived phase (18 degrees per media second), cover rotation, tonearm, and seek surface independently. Pause freezes phase; seeks and playback direction determine it. The scene rebuilds on interaction/layout/content changes, not time-pos notifications. Cached escaped strings and grouped vector strokes avoid repeated native text commands and hundreds of ASS events. Keep stroke polygon winding consistent with round joins. Default/hover/pressed feedback is shared, but play/pause uses a circular highlight. The speed control is text only: hovering and scrolling changes speed by 0.25x within 0.25–4x, consumes that wheel event, and leaves volume alone. No speed icon or popup. Audio speed is retained between songs; leaving audio restores the prior speed.

Additional verification: test-audio-polish.py checks numeric speed scrolling, media-time phase/seek/reverse, spectrum persistence counters, per-file theme stability, and cleanup. On the isolated local test, cover uploads reached 60/s while the whole scene rendered zero times over the same steady interval. This counts updates, not a guarantee of monitor presentation FPS. Left-edge progress and circular play hover were visually checked from native screenshots.

Drawer and transition corrections: information slides from the left; the playlist stays on the right. Native cover clipping follows the relevant drawer side. Tonearm ASS z=2099 must stay strictly above record z=2097; equal z caused right-click redraws to reorder them.

Audio background handoff: defer on_preloaded, disable automatic video selection file-locally, generate and attach the explicit external gradient track, then continue the hook after video-add completes. The VO retains the old gradient during loading and receives the new selected gradient as its first frame. Do not reintroduce a flat ASS shield or wait until file-loaded to add the background: both caused visible transition flashes. Normalize the prepared path through library.path so relative launches reuse the preloaded track. Keep the deferred hook continuation even for stale/cancelled async jobs. File-loaded only subscribes to readiness and does not generate another background.

Footer layout uses a shared 40-DIP inset. The 20-DIP speed label is centered in a hit area fitted to its measured width with equal 6-DIP padding; its right edge retains a DPI-scaled glyph-bearing correction. Place the right control group from right to left using measured artwork widths and a uniform 24-DIP gap. The 160-DIP volume popup follows its actual button anchor; its arrow tip sits 19 DIP above the button center.

Hover geometry is separate from hit geometry: plain glyphs/text change color, pills change their own rounded fill, and sliders highlight only the circular thumb. A volume-shell region consumes background clicks without changing volume. feedback requires an explicit radius to paint any rectangular surface. The shared thumb painter supports light/dark surfaces and distinct hover/pressed states. Hit rectangles are half-open; resolve exactly one topmost complete-scene region and match both its name and position (names repeat for EQ rows/sliders). Menu selection uses a check mark, reserving the hover fill for one row. test-audio-feedback.py and check-audio-feedback.ps1 verify centered rates, equal spacing, popup anchoring, shape-bounded hover pixels, slider capture, and menu-boundary behavior.

test-audio-handoff.py plus check-audio-handoff.ps1 deliberately hold preloading for 250 ms, capture both sides of six switches, and compare six unobstructed gradient patches in every frame against the exact old/new endpoint images. Pixel comparison found no intermediate color (maximum channel difference 0). It also checks fast superseding loads, relative paths, numeric speed/volume routing, and image/video cleanup. At 200% DPI the measured visible left/right footer margins are both 81 px for 0.25×, 1×, 1.5× and 4×.

test-audio-drawers.py checks actual quality facts, panel independence, left drawer, context-menu arm order, rolling/pause/seek spectrum, cached drawing without full-scene repaint, switch-time selected tracks, and video restoration. The chirp fixture verifies different time windows; a separate 12-frame switching capture found no cover-colored background samples. Rolling spectrum uploads measured about 28/s with no overlay removals.

Verification in the Codex workspace work directory: test-audio.py (formats/EQ), test-audio-contracts.py (motion/modes/drawers/search/input/cleanup), existing image/video/lifecycle regressions. Use hidden isolated mpv processes and preserve clipboard data. Do not restart the user's player.

## Image, video and shared operations

`scripts/` contains event handlers; `script-modules/` contains reusable policies and native operations. Image and video menus are separate lists in `viewer-menu-items.lua`; `viewer-menu.lua` only renders and navigates them. Add mode-specific menu actions in that one module.

`viewer-media.lua` owns image detection and image numbering. `detect-image.lua` applies mode changes. `viewer-window.lua` owns initial sizing, maximize/restore and title dragging; `viewer-native.lua` owns Windows calls. `viewer-ui.lua` handles drawing and hit regions, with image and video drawers rendered separately. Keep file-specific actions out of shared window code.

Video startup sizing is configured in `viewer-ui.lua`'s `on_preloaded` hook,
before the first VO window exists. Native `autofit=88%x88%` matches the previous
88%-of-work-area policy while using decoded stream aspect/SAR/rotation. It also
enlarges small sources, so the first visible window already has its final size.
The hook claims the shared initial-fit state to prevent the later UI callback
from resizing it again. Explicit `geometry` is retained. Existing VO windows,
images and audio do not use this startup path. Keep autofit for the window's
lifetime: restoring a file-local autofit at end-file resizes the still-visible
window. `tests/video-window-startup.py` samples visible HWND bounds from process
creation and checks first size, aspect, file switching and explicit geometry.

`viewer-clipboard.lua` dispatches image-pixel versus file copying; `viewer-clipboard-native.lua` owns Windows clipboard formats and memory. Selected information text takes precedence over media copying. `viewer-playlist.lua` enforces same-directory navigation. `viewer-large-image.lua` adds and removes the oversized-image filter before GPU upload. `viewer-lifecycle.lua` closes empty windows.

Windows shell integration is documented in `windows/README.md`. The supplied category SVGs produce independent 16-256 px ICO entries. `taskbar-thumbnail.lua` installs the category fallback as soon as the window exists, keeps it for audio and while video cover recovery is pending, and replaces it with decoded content for images/video. Generation guards discard obsolete capture callbacks. `windows/media-shell-v4.dll` serves per-file content icons for small/list/details views, immediately returning the category fallback on a cold cache and queuing `cover-worker.exe`. Cache keys include source path/size/mtime and extractor version; completion updates only that item. Media decoding stays in bounded external processes, with up to two extraction jobs, a maintained 512 MiB disk cache and five-minute negative caching. The thumbnail adapter uses full-path item/file initialization (its own process-isolation flag is disabled) to pass seekable files to those workers; it only decodes cached generated PNGs in process. Native/WIC/Icaros extraction falls back to FFmpeg at multiple positions and then mpv software decoding. External cover art discovery is disabled. Taskbar failures reuse the worker without seeking the live player. Existing valid default choices remain intact; all new registrations advertise the stable io.mpv.file identity and suppress new-application re-prompt notifications. Registered formats are generated from this binary's defaults plus mpv.conf additions. Decoded tracks remain authoritative; a registered extension alone does not prove codec support. Windows-protected UserChoice entries need the ordinary default-app selection UI when access is denied.

`viewer-svg.lua` bridges this binary's missing SVG decoder using the bundled resvg CLI. A deferred on_load hook changes only stream-open-filename, preserving the actual path, playlist and file actions. Its temporary raster fits within 4096x4096 and is removed after playback; it is not an unlimited-resolution vector renderer.

Shared keyboard bindings live in `input.conf`; modal overrides must preserve Escape-to-quit. Image double-click toggles fullscreen; video double-click does not. Image fitting runs once per window so later manual resizing and restored sizes survive media changes. Test with isolated mpv processes, IPC and synthetic media; avoid restarting a user's open player.

Image interaction polish: `viewer-image-zoom.lua` smooths the wheel input stream by summing overlapping 280 ms quintic responses in logarithmic zoom space. Input only accumulates the bounded target and enqueues its accepted delta; a persistent timer evaluates the entire trajectory from event timestamps. Each new delta starts with zero position, speed and acceleration contribution, preserving C2 continuity of the existing motion. Steady input has about 140 ms of following delay; the last delta finishes exactly 280 ms after its event with zero velocity/acceleration. This finite convolution avoids both repeated acceleration pulses and an unbounded settling tail. The prior fast critically damped spring was continuous but still produced 131% peak-to-peak/mean speed ripple at a 100 ms wheel cadence; the new deterministic test measures 2.85% (under 4% across 30/60/100/150 ms cadences). GPU camera sampling follows the actual display refresh rate measured before motion, bounded to 20-500 Hz; motion depends on elapsed time, not tick count. Do not oversample uniforms at four times refresh: this contends with presentation and produces uneven camera sampling despite an apparently correct average frame rate. The native fallback retains its previous timer policy.

`viewer-image-view.lua` owns the floating-point image camera. Native `video-zoom` is not suitable for smooth image motion: mpv `video/out/aspect.c` truncates scaled dimensions, destination positions and source cropping to integers, so internal image features can move backwards even when OSD bounds and zoom values appear smooth. A one-notch (0 to 0.16) rendered-pixel control measured 2.29 px horizontal / 1.25 px vertical peak-to-peak trajectory error. Do not use numeric zoom/OSD measurements alone as evidence that spatial jitter is fixed.

The configured `gpu-next` backend uses `shaders/viewer-image-transform.glsl`, a resizable MAIN hook that samples the original image texture. Native unscaled mode plus fixed `video-scale-x/y` fill the reserved canvas; these change only on layout/rotation, never per animation frame. Source aspect/dimensions remain intact. One `glsl-shader-opts` update atomically publishes all four namespaced DYNAMIC float uniforms (center and span), avoiding shader recompilation and mixed zoom/pan states. Screen coordinates are mapped back through the native 0/90/180/270-degree rotation. The shader integrates a fixed 4x4 footprint during minification and antialiases image edges; zoomed views sample the original texture, not a previously downscaled window image. Explicitly selecting another VO retains the old `viewer-image-zoom-native.lua` fallback, including its integer-crop limitation.

Unpaused still images also require `interpolation-preserve=no` while this renderer is active. Otherwise gpu-next updates shader uniforms but preserves libplacebo's rendered-frame cache: the displayed window remains unchanged until another operation (such as opening the menu) invalidates it. mpv's screenshot commands render separately and can falsely pass in this state. The image view saves/restores the user's cache setting. `tests/image-zoom-window.py --output <artifact directory>` exercises the actual WHEEL_UP/DOWN bindings with debug instrumentation disabled, then samples the test process's presented window through Win32 PrintWindow. It must observe multiple changing frames without opening a menu or issuing any mpv screenshot command; it also verifies restoration when leaving image mode. Keep both the window-presentation test and the rendered-coordinate test.

During GPU wheel animation, `begin_motion` temporarily raises mpv's nominal `display-fps-override` to four times the original rate (240-1000 Hz). This gives the manual-redraw limiter in `video/out/vo.c` headroom: it otherwise waits another full refresh interval when a redraw arrives early, on top of swapchain/vsync pacing. The physical display mode and vsync are not changed. Settling, cancellation and file/mode cleanup restore the exact prior override, including a user-specified value. The animation timer uses the original rate, not the temporary override. A local 60 Hz full-configuration test measured about 59.23 rendered frames/s with consecutive camera sample gaps of 16-18 ms (p95 18 ms). The original redraw path measured 50.62 frames/s; raising the redraw allowance alone restored roughly 60 frames/s but still produced alternating 31/4 ms sample gaps. Matching the camera timer to the actual display rate removed that uneven sampling in this test. Production updates use one synchronous native map setter; there is no asynchronous parameter queue to survive reset or file changes. `tests/image-zoom-window.py --cadence --output <directory>` overlays a test-only GPU frame counter and camera-sample timestamp and reads them from the Windows window. It accounts for skipped captures using the rendered counter and checks sustained cadence plus restoration. Add --single-notch to measure a single real WHEEL_UP binding instead of sustained script input. Tests load the complete real script configuration. The UI reads observed window dimensions for input routing, avoiding repeated synchronous VO dimension queries during wheel input. These timestamps describe the camera sample consumed by a rendered frame, not physical scan-out time; this does not claim zero jitter or equivalence to Photos on every display.

The camera persists across settled gestures. Pointer relocation uses the last submitted floating-point transform. Image dragging, menu zoom, fit, resize, drawer/fullscreen changes and file/mode cleanup all use the same camera; menu zoom anchors at canvas center. Existing user shaders/options are preserved. Leaving image mode restores native scale/unscaled/alignment/pan and capture settings. Image copy/save use software source captures while the viewport shader is active, preserving original dimensions and pixels rather than exporting the transformed canvas. This bypasses GPU color processing for those captures. Tests or tools taking **window** screenshots must temporarily set `screenshot-sw=no` to inspect the actual GPU view, then restore the setting.

Images wider than 16:9 or taller than 9:16 use a fill crop in the camera. Initial and reset alignment anchors the first source edge (left for wide images, top for tall images); later pan/zoom and window resizes preserve that edge until the user moves the camera. Initial window fitting uses a 16:9 or 9:16 viewport and native image height/width as its preferred size. If that size exceeds the current monitor, the outer window is capped at 70% of monitor width and 80% of monitor height. Images inside those ratio limits retain the existing monitor-fit sizing.

`tests/image-window-fit.py` opens wide, tall and oversized synthetic images in isolated full-config windows. It reads actual window bounds, viewport dimensions and camera shader uniforms to check the ratio, natural-size fit/cap and source-edge alignment.

`tests/image-zoom.lua` verifies both backends: C2 continuity, cadence ripple, bounded completion, frame-rate independence, pointer relocation, pan, limits and resource restoration. `tests/image-zoom-render.py --output <artifact directory>` uses an isolated mpv and the test-only clock in `image-zoom-probe.lua`; it captures 34 GPU-rendered poses per case and tracks a green fiducial's pixel centroid. It compares the native control with zoom in/out, all four rotations and already zoomed/panned views with a relocated anchor. On the local run the native control's 2.29 px error fell below 0.12 px for the single-notch cases and below 0.15 px for previously panned/zoomed views. The regression limit is 0.25 px peak-to-peak residual after subtracting the expected continuous trajectory. These are actual image-pixel measurements, not monitor frame-presentation guarantees. Additional real-input checks cover overlapping/reversed wheel events, drag then zoom, reset, file changes, menu shader coexistence, link cursor and image/video cleanup. Source-image capture was compared pixel-for-pixel with the fixture.

Image zoom does not rebuild static chrome. Window dimensions/DPI and explicit drawer/mode changes still update layout. Never paint the configured canvas RGB into MAIN: it would acquire the photo's input ICC transform. For opaque images, MAIN samples the photo, then PREOUTPUT applies subpixel coverage to the color-managed RGB and supplies four components for libplacebo's native background blend. Both hooks consume the same camera uniforms before output rotation. Sources with alpha instead apply coverage to premultiplied RGBA in MAIN and retain their native transparency pipeline. In both cases the renderer supplies the background color inside and outside the viewport. An ASS matte following delayed bounds can cover the moving image and must not be used in image mode.

`tests/image-canvas-color.py --output <directory>` compares Win32 PrintWindow pixels with a native mpv reference. It inserts a linear Display P3 ICC profile into an otherwise byte-identical JPEG and also checks a translucent PNG. After zoom and pan it checks four exposed strips, interior color and both sides of each edge at five quarter-pixel offsets. The default OpenGL SDR reference requires #202020. Use `--gpu-api d3d11` to compare against the local swapchain's native border; `--baseline <old viewer-image-transform.glsl>` additionally captures the previous behavior. Locally the untagged/tagged pair went from #202020/#636363 to #202020/#202020 on OpenGL, and from #202020/#9E9E9E to the native #313131 on D3D11. These are measurements from the generated fixture and local windows, not a diagnosis of another machine's display mode.

The blue local path in the image drawer uses clipped text-run hit areas; a click selects the file in Explorer, while dragging still selects text. Hover uses Windows `IDC_HAND`, respecting the system pointer theme. Grab/grabbing pointers remain editable SVGs; `cursors/build-cursors.cjs` (Node + sharp) renders seven DPI sizes directly from the vectors into CUR files with matching palm hotspots.

`viewer-menu-glass.lua` adds a rounded, localized OUTPUT shader only while the context menu is open on gpu/gpu-next. Coordinates account for video margins, zoom and pan. It blurs the media behind the translucent ASS surface; text stays sharp, and non-video UI beneath the menu is only tinted. Other video outputs retain the translucent surface. Shader sources are immutable per geometry: mpv caches parsed shaders by filename, so overwriting two alternating files left the blur at an old position from the third right-click onward. Each new geometry gets a unique process-specific filename; returning to identical geometry reuses its unchanged source. The module preserves unrelated user shaders, removes its hook on close, and deletes all owned temporary sources on shutdown. `tests/menu-glass.lua` models the filename cache and tests geometry reuse/cleanup; screenshot comparisons on gpu and gpu-next cover eight successive positions without residual blur outside the menu. Right-click while open dismisses the old menu and reopens the root at the pointer; pending input-binding timers are cancelled first.

Media switching and content validation: cover-worker must identify actual streams before invoking generic Shell thumbnail providers; extension labels never authorize a cover or determine its decoded kind. Successful covers carry a `.validated` marker; older entries are revalidated. `media-shell-v11.dll` and `viewer-taskbar-group-v3.dll` implement this policy and stable taskbar identity. A window adopts its first decoded media category as its taskbar group and retains it across subsequent files (including category changes); captions and content icons update without replacing AppID or temporarily reinstalling a fallback. Explorer may cache a combined group caption; do not change AppID to force that caption to refresh. `tests/content-identity.py` checks TypeScript, PNG and MPEG-TS sharing the `.ts` extension, and verifies HWND/AppID stability through image/video transitions. Video zoom controls use `no-osd` for buttons, slider dragging and reset, so no `video-zoom:` message overlays the title.

`viewer-folder-preview.lua` handles a separate Windows cache: composed folder
covers. On local moving-video `file-loaded`, it asynchronously requests a forced
thumbnail refresh of the source, containing folder and one parent through
`cover-worker` / `folder-preview.h`. It does not watch Explorer, recurse through
directories, or install a background startup service. Requests are bounded,
serialized per player, and cancelled at shutdown. Images/audio/URLs are excluded
using decoded tracks. Windows still chooses the folder cover's constituent items.
The integration test `video-folder-preview.py` seeds stale red folder covers and
opens a green replacement video through the real player: the two requested
folders update while the higher ancestor cache remains pixel-identical.

Seekbar availability uses `viewer-cache-ranges.lua` for both the main track and
the persistent buffer strip. Demuxer `reader-pts` can lead presented playback by
the decoder queue depth; it is not the left edge of all loaded data. Merge actual
seekable islands with the active forward buffer, extending only that active
interval back to playback while not seeking. Keep unrelated gaps and never
extend an old cache tail forward to a playhead beyond it. Inspection coverage
still controls solid-gray versus hatched rendering; orange progress and damage
evidence keep their existing layering. `tests/cache-ranges.lua` checks queue/seek
boundaries; `tests/seekbar-cache-queue.py` checks actual rendered pixels with a
real cache and decoder read-ahead.

Large images: `viewer-image-stream.lua` owns the native scanline worker and rawvideo
input, while `viewer-image-view.lua` continues to own the single image camera.
Logical dimensions come from the source header; transport dimensions come from
the ready message, never an early `video-out-params` that may still describe the
previous/placeholder frame. Camera initialization retries on `video-reconfig`
when `file-loaded` precedes VO creation. This avoids a cropped atlas/blank screen.

`viewer-image-tiles.glsl` replaces per-camera ROI frames with persistent 256x256
GPU pages. The source worker keeps the full original pixels and linear mip pyramid
in RAM. Images fitting the 512 MiB GPU page budget are fully pinned; large sources
use coarse pinned levels plus visible/prefetched LRU pages. Camera motion samples
source coordinates directly and does not upload a replacement viewport. Slot
identities reject stale mappings; packet generations protect newer content during
redraw. The GPU page table is initialized explicitly, not left as undefined memory.

Protocol 5 uses incremental 16-tile planar float32 packets with declared extended
sRGB/working primaries. Encoded pixels remain encoded in GPU storage; only
minification interpolates in linear light. Avoid an extra decode/store-half/encode
round trip: it visibly perturbs saturated ICC colors. Source coverage uses the
same atomic camera as pixels and native alpha composition supplies the canvas.
No independent mask or source-color gray fill is permitted.

Transport geometry is independent of presentation: keepaspect=no, unscaled=no,
scale-x/y=1 keep MAIN's packet uncropped, including between resize callbacks.
libplacebo may crop/merge planes BEFORE MAIN; a valid page ID alone cannot prove
valid pixel payload. The upload validates packet dimensions, signature and bounds
before touching storage. The display shader reserves chrome margins itself and
uses current output dimensions to preserve image aspect before Lua catches up.
Margins, layout dimensions and camera coordinates are one atomic uniform update.

The worker publishes source dimensions and listener readiness before allocation,
full decode or mip construction. Initial window geometry uses those dimensions
before VO creation. The shader is installed in on_preloaded, before packet input;
camera startup reuses it without recreating storage. Empty packets continue until
the current load's uniquely named upload pass executes and Lua publishes a camera.
There is no fixed bootstrap timestamp dependency. A bounded allocation retry
covers delayed memory/commit release on reopen; real failures remain visible.

`windows/image-preview.h` shares a bounded overview between the tile worker and
the Shell cover worker. The cold scanline EXR overview averages horizontally and
samples rows; it is provisional, not a full-resolution or exact-area substitute.
The player uploads it to its real mip level only after the shader handshake,
using the existing source coordinates, premultiplied float gamut and output
color conversion. Full decoding replaces those same pages with exact mip pixels
before normal detail uploads. No extra overlay, image boundary or camera exists.
The exact overview is cached for subsequent opens (maximum dimension 512, disk
budget 256 MiB, source path/size/mtime/version key, per-source mutex and atomic
publication). Small TIFFs decode directly on the first open and reuse their
exact overview on subsequent opens. Cache writes are optional to playback.

Tiled-image taskbar icons use the original source cover, never a screenshot of
the loading canvas or current zoom. The cover worker retains content probing and
adds the native `--preview source output.png` route before general decoders.
Shell PNG/ICO output is explicitly converted to SDR sRGB; player previews remain
in the source working gamut. Completion refreshes the existing Shell item/icon.
The currently loaded player script is not hot-replaced in an existing window.
Actual window, HICON and Shell pixel results and cold-start limits are recorded
in [the preview report](../task-records/2026-11-21-viewer-regression.md).

Geometry is restored explicitly on file transitions, not by file-local options:
mpv restores file-local geometry before quit callbacks while the last VO frame is
still visible. On quit, keep the last shader and native geometry until VO teardown.
Worker cancellation and temporary-file cleanup still run. Normal transitions also
remove a preinstalled shader if camera initialization never completed.

File handoff retains the previous tiled renderer (including its geometry, color
declaration and shader file) after stopping its producer. The next on_preloaded
replaces old/new shaders in one list update, rather than exposing raw packets
between end-file/start-file and file-loaded. The new cache rejects packets from
the previous worker using an instance token; signature and coordinates alone
cannot distinguish two sources. Supported TIFF composites use this path at all
dimensions, avoiding a native/tiled handoff merely because adjacent images straddle
16000 pixels. Small unsupported TIFF layouts keep native decoding. Actual adjacent
frame regression and limits are recorded in the [handoff report](../task-records/2026-11-21-viewer-regression.md).

Never treat CPU send completion or page identity as proof of intact GPU pixels.
Regression tests compare original payloads after resize/fullscreen/restore, with
samples in every level-0 tile, as well as page-table identities. New shader files
are unique per load. The strict intermediate-frame test still reproduces whole
window stretching in mpv's presentation path: this is NOT fixed by the cache
changes. See the [transition audit](../task-records/2026-11-21-viewer-regression.md).

The **1** binding/menu aligns the original pixel grid at 100%; zoom reaches at least
12800%. Displaying a source pixel as a larger block does not add new source detail.
`image-tile-interaction.py` measures moving window pixels, including minification
and extreme zoom; `image-tile-large-interaction.py` measures cache misses on the real
64K EXR. `large-image-oracle.py` independently decodes source regions, and
`large-image-color.py` retains the direct-ICC difference check. Detailed memory,
precision, format and unverified-environment limits are in MEDIA-SOURCES.md and
[the GPU cache report](../task-records/2026-11-21-viewer-regression.md).
