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

Audio rendering: a timer paced at the real display refresh rate (60 Hz fallback) updates playback-time-derived phase (18 degrees per media second), cover rotation, tonearm, and seek surface independently. Pause freezes phase; seeks and playback direction determine it. The scene rebuilds on interaction/layout/content changes, not time-pos notifications. Cached escaped strings and grouped vector strokes avoid repeated native text commands and hundreds of ASS events. Keep stroke polygon winding consistent with round joins. Default/hover/pressed feedback is shared, but play/pause uses a circular highlight. The speed control is text only: hovering and scrolling changes speed by 0.25x within 0.25–4x, consumes that wheel event, and leaves volume alone. No speed icon or popup. Audio speed is retained between songs; leaving audio restores the prior speed.

Additional verification: test-audio-polish.py checks numeric speed scrolling, media-time phase/seek/reverse, spectrum persistence counters, per-file theme stability, and cleanup. On the isolated local test, cover uploads reached 60/s while the whole scene rendered zero times over the same steady interval. This counts updates, not a guarantee of monitor presentation FPS. Left-edge progress and circular play hover were visually checked from native screenshots.

Drawer and transition corrections: information slides from the left; the playlist stays on the right. Native cover clipping follows the relevant drawer side. Tonearm's internal ASS ordering (2099) must stay above record (2097). The four cached ASS components now form one submitted overlay at z=2100; their internal order is preserved when concatenating events.

Audio background handoff: defer on_preloaded, disable automatic video selection file-locally, generate and attach the explicit external gradient track, then continue the hook after video-add completes. The VO retains the old gradient during loading and receives the new selected gradient as its first frame. Do not reintroduce a flat ASS shield or wait until file-loaded to add the background: both caused visible transition flashes. Normalize the prepared path through library.path so relative launches reuse the preloaded track. Keep the deferred hook continuation even for stale/cancelled async jobs. File-loaded only subscribes to readiness and does not generate another background.

Audio continuity: audio-only `on_preloaded` raises `audio-buffer` to at least
1 second, retaining larger user values. This is decoded PCM scheduling headroom,
not a conversion/resampling rule. Use a file-local option so video automatically
gets its configured buffer back. Pause and seeks still use mpv's native control
and flush paths. Do not raise the entire process to realtime priority.

The static audio theme supplies its 16x12 luminance grid directly from the
generated BMP (accounting for bottom-up rows). `viewer-contrast` accepts that grid
and retains shadow easing without screenshot commands. A playing audio clock
must never trigger the video sampler's periodic full-frame `screenshot-raw`:
the old 600 ms loop read about 12 MiB every time and coupled music to GPU readback
latency. Video continues using its existing asynchronous moving-frame sampler.

Byte-cache mutexes protect lookup/LRU/accounting only. Disk reads, decryption and
source construction must run outside shared cache locks; recheck entries after
relocking to handle simultaneous misses without duplicate accounting. A slow
neighbor/analysis read must not block a cached playback read on another source.
`tests/audio-continuity.py` measures process-specific WASAPI loopback PCM with
controlled CPU contention/main-thread stalls; `tests/audio-buffer-policy.py`
checks transport controls and restoration; `tests/media-cache-contention.py`
compares the old/new lock scope. See the
[continuity report](../task-records/2026-11-23-audio-continuity.md) for measurements
and limits; synthetic stress is not a trace of the user's actual game session.

Footer layout uses a shared 40-DIP inset. The 20-DIP speed label is centered in a hit area fitted to its measured width with equal 6-DIP padding; its right edge retains a DPI-scaled glyph-bearing correction. Place the right control group from right to left using measured artwork widths and a uniform 24-DIP gap. The 160-DIP volume popup follows its actual button anchor; its arrow tip sits 19 DIP above the button center.

Hover geometry is separate from hit geometry: plain glyphs/text change color, pills change their own rounded fill, and sliders highlight only the circular thumb. A volume-shell region consumes background clicks without changing volume. feedback requires an explicit radius to paint any rectangular surface. The shared thumb painter supports light/dark surfaces and distinct hover/pressed states. Hit rectangles are half-open; resolve exactly one topmost complete-scene region and match both its name and position (names repeat for EQ rows/sliders). Menu selection uses a check mark, reserving the hover fill for one row. test-audio-feedback.py and check-audio-feedback.ps1 verify centered rates, equal spacing, popup anchoring, shape-bounded hover pixels, slider capture, and menu-boundary behavior.

test-audio-handoff.py plus check-audio-handoff.ps1 deliberately hold preloading for 250 ms, capture both sides of six switches, and compare six unobstructed gradient patches in every frame against the exact old/new endpoint images. Pixel comparison found no intermediate color (maximum channel difference 0). It also checks fast superseding loads, relative paths, numeric speed/volume routing, and image/video cleanup. At 200% DPI the measured visible left/right footer margins are both 81 px for 0.25×, 1×, 1.5× and 4×.

test-audio-drawers.py checks actual quality facts, panel independence, left drawer, context-menu arm order, rolling/pause/seek spectrum, cached drawing without full-scene repaint, switch-time selected tracks, and video restoration. The chirp fixture verifies different time windows; a separate 12-frame switching capture found no cover-colored background samples. Rolling spectrum uploads measured about 28/s with no overlay removals.

Verification in the Codex workspace work directory: test-audio.py (formats/EQ), test-audio-contracts.py (motion/modes/drawers/search/input/cleanup), existing image/video/lifecycle regressions. Use hidden isolated mpv processes and preserve clipboard data. Do not restart the user's player.

## Image, video and shared operations

### Continuous UI scrolling and presentation

`viewer-motion.lua` implements bounded additive 220 ms quintic wheel responses,
using the same finite impulse principle as image zoom. Wheel input updates the
target, not the displayed offset. Repeated and reversed input preserves the
current position; elapsed time determines motion regardless of callback cadence.
Audio playlists/info, EQ, lyrics, image/video info, searchable selection lists
(including horizontal scrolling) and overflowing context menus use this policy.
Viewport clipping and hit-testing must use displayed offsets. Pointer-down on an
audio row or selectable info text cancels the pending scroll before activating it.
Search, media changes and closed panels reset their trajectories.

Each audio playlist opening clears the former search and reveals the current
source in the actual queue, centered where list bounds allow, without changing
playback. The opening frame prepares visible rows/font metrics off-screen before
advancing the slide. Filtered entries are cached and only visible rows are drawn.
The thumbnail atlas owns viewport clipping; never crop and resample individual
covers on each fractional scroll. Empty and unchanged atlases skip uploads.

`viewer-animation.lua` is the sole owner of temporary manual-redraw headroom.
Camera/UI clients acquire separate leases through `viewer-motion.lua`; the last
release restores the user's prior setting. Overrides apply only to images,
audio's static background, or paused video, never playing video. Preserve the
real refresh rate separately before changing `display-fps-override`: mpv can
report the nominal override through `display-fps`, which must not accelerate the
UI timer. Minimized audio releases its lease. No extra decoded media is needed.

`tests/ui-motion.lua` checks continuous impulses, reversal, bounds, cancellation
and frame-rate independence. `tests/ui-scrolling.py --output <ignored-dir>` uses
isolated players to check current-row reveal/reopening, continuous offsets,
click targets, image camera lease restoration, playback timing, and covered
playlists. Render times are Lua submission costs, not GPU presentation latency.
PrintWindow captures can verify intermediate pixels but are too slow/unreliable
on some GPU windows to establish an end-to-end 60/120/144 Hz guarantee.

All three information drawers render existing local file paths as blue links.
`viewer-video-info.lua` attaches the original file path to the location row;
`viewer-audio-info.lua` preserves it. Both renderers pass that target through
`viewer-info-text.lua`, including wrapped lines and clipped hit regions. A left
button release on the same link reveals/selects the file in Explorer only when
the gesture was not canceled or dragged beyond 4 DPI-scaled pixels. Text drag
selection and copying remain available; remote source addresses stay plain text.
Audio uses a darker blue on its light drawer. Audio scene publication is kept in
`finish_frame` to avoid LuaJIT's 60-upvalue limit in the main render closure.

Neighbor comparison caching is owned by `viewer-neighbor-cache.lua` for native
source bytes and `viewer-image-stream.lua` for TIFF/EXR sessions. Both follow the
actual current playlist, not a separately enumerated directory. The image camera
keeps bounded per-source poses. Restore a pose before publishing uniforms; never
publish fit first or reset it in a delayed file-mode notification. A tiled revisit
must reuse the worker/shader identity, skip provisional previews, and replay exact
pages without resetting slot generations. File changes and neighbor eviction
invalidate sessions; shutdown cancels every pooled worker. Native AV comparison
read-ahead stores compressed bytes, not decoded frames. Limits, source identity,
test contracts and measured presentation latency are in `MEDIA-SOURCES.md` under
Adjacent comparison cache.

Content routing: `viewer-content.lua` and `windows/media-content.h` read the same
bounded rules in `media-signatures.conf`. Actual signatures select TIFF/EXR
viewport readers and PSD/PSB/NCM adapters, regardless of filename. The decoder
still validates the complete input; matching magic bytes cannot authorize a
thumbnail. Unknown signatures use ordinary media probing. Format labels use
content or decoded container/codec, never the suffix. Ordinary playback keeps
the original path; external analysis/cover generation uses the source service's
seekable, extension-free raw byte URL to prevent FFmpeg filename-biased probing.
Directory discovery may use suffix hints for unknown content, separately from
validation. `tests/content-routing.py` covers renamed images, videos, cover-bearing
audio, reverse adapter renames, pixels, analysis and a real Shell thumbnail.
Cover validation markers now contain `content-routing-v2`; old success/failure
markers can be retired with `cover-worker --repair-content-cache`. Cache pruning
shares the generation lock and skips recently published entries, preserving
their content category during concurrent thumbnail requests.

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

Image startup uses the same pre-VO boundary. `on_preloaded` reads demuxed image
dimensions (or the tiled worker's source dimensions), then prepares window size,
native DPI, chrome and the initial camera before releasing the first frame.
`prepare_image_window` respects explicit geometry and the existing one-fit-per-
window state. Do not defer normal image sizing to an 80 ms file-loaded timer:
that exposed the source-shaped window, especially for long images.

`viewer-image-orientation.lua` normalizes non-mirrored JPEG EXIF rotation using
lossless decoded-frame transpose/flip filters, then replaces the consumed rotation
tag. ICC and pixel precision continue through the existing decoder/filter path.
User rotation remains a separate output rotation. This makes saved orientation
travel with each frame, avoiding application of the next file's rotation to the
previous frame. Only owned filter labels are replaced. Mirrored EXIF orientations
remain on the decoder's existing path.

`viewer-clipboard.lua` dispatches image-pixel versus file copying; `viewer-clipboard-native.lua` owns Windows clipboard formats and memory. Selected information text takes precedence over media copying. `viewer-playlist.lua` owns directory scope, including optional nested-folder flattening. `viewer-large-image.lua` adds and removes the oversized-image filter before GPU upload. `viewer-lifecycle.lua` closes empty windows.

Windows shell integration is documented in `windows/README.md`. The supplied category SVGs produce independent 16-256 px ICO entries. `taskbar-thumbnail.lua` installs the category fallback as soon as the window exists, keeps it for audio and while video cover recovery is pending, and replaces it with decoded content for images/video. Generation guards discard obsolete capture callbacks. `windows/media-shell-v4.dll` serves per-file content icons for small/list/details views, immediately returning the category fallback on a cold cache and queuing `cover-worker.exe`. Cache keys include source path/size/mtime and extractor version; completion updates only that item. Media decoding stays in bounded external processes, with up to two extraction jobs, a maintained 512 MiB disk cache and five-minute negative caching. The thumbnail adapter uses full-path item/file initialization (its own process-isolation flag is disabled) to pass seekable files to those workers; it only decodes cached generated PNGs in process. Native/WIC/Icaros extraction falls back to FFmpeg at multiple positions and then mpv software decoding. External cover art discovery is disabled. Taskbar failures reuse the worker without seeking the live player. Existing valid default choices remain intact; all new registrations advertise the stable io.mpv.file identity and suppress new-application re-prompt notifications. Registered formats are generated from this binary's defaults plus mpv.conf additions. Decoded tracks remain authoritative; a registered extension alone does not prove codec support. Windows-protected UserChoice entries need the ordinary default-app selection UI when access is denied.

`viewer-svg.lua` bridges this binary's missing SVG decoder using the bundled resvg CLI. A deferred on_load hook changes only stream-open-filename, preserving the actual path, playlist and file actions. Its temporary raster fits within 4096x4096 and is removed after playback; it is not an unlimited-resolution vector renderer.

Shared keyboard bindings live in `input.conf`; modal overrides must preserve Escape-to-quit. Image double-click toggles fullscreen; video double-click does not. Image fitting runs once per window so later manual resizing and restored sizes survive media changes. Test with isolated mpv processes, IPC and synthetic media; avoid restarting a user's open player.

Directory navigation is prepared once by `viewer-playlist.lua` before source
adapters run. `explorer-order.exe` reads the matching Explorer folder's view order;
the shared source-playlist module filters it by configured categories while
preserving the opened file's index. Native PNG/video and adapted TIFF/PSD/NCM no
longer have separate ordering rules. Without an available matching view, use
Windows natural filename order. The helper is asynchronous with a 500 ms bound;
late/cancelled results cannot alter a newer file's list. Explicit playlists and
disabled auto-discovery retain their existing behavior. Video starts in list
mode; audio keeps its previous shuffle default, and user-selected modes persist.
See `MEDIA-SOURCES.md` for snapshot/fallback boundaries and
`tests/explorer-playlist.py` for real Explorer ascending/descending/date tests.

The **展平文件列表** submenu is shared by image/audio/video menus. Its
fixed-root, files-before-subdirectories DFS snapshot is built asynchronously by
the Explorer-order helper and filtered incrementally by the playlist owner.
**从当前展平** anchors at the current file's directory; **从父目录展平**
anchors at that directory's parent (at a filesystem root, it stays at the root).
Selecting the other scope rebuilds from that scope; selecting the checked scope
disables flattening and rebuilds only the current file's directory. The
`flatten-scope` property tracks `current` / `parent`; failed or canceled scans
restore the previously committed scope. The helper's `--tree-parent` mode returns
the actual traversal root, avoiding synthetic filenames and inconsistent path
calculations. Both scopes retain content-based filtering and identical DFS order. Never implement this with `loadlist replace` or a new current
entry: keep the decoder, playback position and image camera alive by retaining
the current playlist ID. Publish `playlist-generation` only after the complete
list is installed. `viewer-playback.lua` then reshuffles the new list if needed;
the audio drawer and neighbor cache use that same list. Default same-directory
pruning is disabled within the fixed root. Pending scans must be canceled on
new loads, replacement requests and shutdown. See `MEDIA-SOURCES.md` for bounds,
link handling and Explorer fallback, and `tests/flatten-playlist.py` for coverage.

Image interaction polish: `viewer-image-zoom.lua` smooths the wheel input stream by summing overlapping 280 ms quintic responses in logarithmic zoom space. Input only accumulates the bounded target and enqueues its accepted delta; a persistent timer evaluates the entire trajectory from event timestamps. Each new delta starts with zero position, speed and acceleration contribution, preserving C2 continuity of the existing motion. Steady input has about 140 ms of following delay; the last delta finishes exactly 280 ms after its event with zero velocity/acceleration. This finite convolution avoids both repeated acceleration pulses and an unbounded settling tail. The prior fast critically damped spring was continuous but still produced 131% peak-to-peak/mean speed ripple at a 100 ms wheel cadence; the new deterministic test measures 2.85% (under 4% across 30/60/100/150 ms cadences). GPU camera sampling follows the actual display refresh rate measured before motion, bounded to 20-500 Hz; motion depends on elapsed time, not tick count. Do not oversample uniforms at four times refresh: this contends with presentation and produces uneven camera sampling despite an apparently correct average frame rate. The native fallback retains its previous timer policy.

`viewer-image-view.lua` owns the floating-point image camera. Native `video-zoom` is not suitable for smooth image motion: mpv `video/out/aspect.c` truncates scaled dimensions, destination positions and source cropping to integers, so internal image features can move backwards even when OSD bounds and zoom values appear smooth. A one-notch (0 to 0.16) rendered-pixel control measured 2.29 px horizontal / 1.25 px vertical peak-to-peak trajectory error. Do not use numeric zoom/OSD measurements alone as evidence that spatial jitter is fixed.

The configured `gpu-next` backend uses `shaders/viewer-image-transform.glsl`, a resizable MAIN hook that samples the original image texture. Both ordinary and tiled images use native `keepaspect=no`, `video-unscaled=no`, and unit X/Y scales. The shader reserves chrome and owns image aspect, so changing source dimensions cannot inherit an old native stretch. Initial/reset fitting derives aspect from the currently rendered texture; subsequent zoom/pan uses the floating-point camera. One `glsl-shader-opts` update publishes camera and layout uniforms together. Screen coordinates are mapped back through native output rotation. The shader integrates a fixed 4x4 footprint during minification and antialiases image edges; zoomed views sample the original texture, not a previously downscaled window image. Explicitly selecting another VO retains the old `viewer-image-zoom-native.lua` fallback, including its integer-crop limitation.

Image `start-file`/`end-file` stop input and requests but retain the current
presentation. The next preload replaces the camera; leaving image mode restores
the originally saved settings. Do not tear down and restore native scale between
adjacent images. A 1x1 GPU storage texture records the current source dimensions
in the same render operation; PREOUTPUT uses it for initial coverage after ICC.
It is neither a separately timed mask nor an alpha modification before color
conversion. D3D11 coverage uses the analytic affine derivative because Shader
Model 5 forbids derivatives of storage-image loads.

`tests/image-window-transition.py` polls visible HWND bounds from process creation
and compares actual presented canvas pixels with settled endpoints during native
image startup and left/right navigation. Fixtures include normal/wide/long PNG,
transparent PNG, EXIF-rotated JPEG, PSD and PSB. TIFF startup participates in the
size check; its progressively loaded mip levels use the independent pixel oracle
in `tests/image-directory-handoff.py`. Polling/PrintWindow do not capture every
physical display scanout.

Unpaused still images also require `interpolation-preserve=no` while this renderer is active. Otherwise gpu-next updates shader uniforms but preserves libplacebo's rendered-frame cache: the displayed window remains unchanged until another operation (such as opening the menu) invalidates it. mpv's screenshot commands render separately and can falsely pass in this state. The image view saves/restores the user's cache setting. `tests/image-zoom-window.py --output <artifact directory>` exercises the actual WHEEL_UP/DOWN bindings with debug instrumentation disabled, then samples the test process's presented window through Win32 PrintWindow. It must observe multiple changing frames without opening a menu or issuing any mpv screenshot command; it also verifies restoration when leaving image mode. Keep both the window-presentation test and the rendered-coordinate test.

During GPU wheel animation, `begin_motion` acquires a shared presentation lease (`viewer-animation.lua`) which temporarily raises mpv's nominal `display-fps-override` to four times the original rate (240-1000 Hz). This gives the manual-redraw limiter in `video/out/vo.c` headroom: it otherwise waits another full refresh interval when a redraw arrives early, on top of swapchain/vsync pacing. The physical display mode and vsync are not changed. Settling, cancellation and file/mode cleanup restore the exact prior override, including a user-specified value. The animation timer uses the original rate, not the temporary override. A local 60 Hz full-configuration test measured about 59.23 rendered frames/s with consecutive camera sample gaps of 16-18 ms (p95 18 ms). The original redraw path measured 50.62 frames/s; raising the redraw allowance alone restored roughly 60 frames/s but still produced alternating 31/4 ms sample gaps. Matching the camera timer to the actual display rate removed that uneven sampling in this test. Production updates use one synchronous native map setter; there is no asynchronous parameter queue to survive reset or file changes. `tests/image-zoom-window.py --cadence --output <directory>` overlays a test-only GPU frame counter and camera-sample timestamp and reads them from the Windows window. It accounts for skipped captures using the rendered counter and checks sustained cadence plus restoration. Add --single-notch to measure a single real WHEEL_UP binding instead of sustained script input. Tests load the complete real script configuration. The UI reads observed window dimensions for input routing, avoiding repeated synchronous VO dimension queries during wheel input. These timestamps describe the camera sample consumed by a rendered frame, not physical scan-out time; this does not claim zero jitter or equivalence to Photos on every display.

The camera persists across settled gestures. Pointer relocation uses the last submitted floating-point transform. Image dragging, menu zoom, fit, resize, drawer/fullscreen changes and file/mode cleanup all use the same camera; menu zoom anchors at canvas center. Existing user shaders/options are preserved. Leaving image mode restores native scale/unscaled/alignment/pan and capture settings. Image copy/save use software source captures while the viewport shader is active, preserving original dimensions and pixels rather than exporting the transformed canvas. This bypasses GPU color processing for those captures. Tests or tools taking **window** screenshots must temporarily set `screenshot-sw=no` to inspect the actual GPU view, then restore the setting.

Images wider than 20:9 or taller than 9:20 use a fill crop in the camera. Initial and reset alignment anchors the first source edge (left for wide images, top for tall images); later pan/zoom and window resizes preserve that edge until the user moves the camera. Initial window fitting uses a 20:9 or 9:20 viewport and native image height/width as its preferred size. If that size exceeds the current monitor, the outer window is capped at 70% of monitor width and 80% of monitor height. Images inside those ratio limits retain the existing monitor-fit sizing.

`tests/image-window-fit.py` opens wide, tall and oversized synthetic images in isolated full-config windows. It reads actual window bounds, viewport dimensions and camera shader uniforms to check the ratio, natural-size fit/cap and source-edge alignment.

`tests/image-zoom.lua` verifies both backends: C2 continuity, cadence ripple, bounded completion, frame-rate independence, pointer relocation, pan, limits and resource restoration. `tests/image-zoom-render.py --output <artifact directory>` uses an isolated mpv and the test-only clock in `image-zoom-probe.lua`; it captures 34 GPU-rendered poses per case and tracks a green fiducial's pixel centroid. It compares the native control with zoom in/out, all four rotations and already zoomed/panned views with a relocated anchor. On the local run the native control's 2.29 px error fell below 0.12 px for the single-notch cases and below 0.15 px for previously panned/zoomed views. The regression limit is 0.25 px peak-to-peak residual after subtracting the expected continuous trajectory. These are actual image-pixel measurements, not monitor frame-presentation guarantees. Additional real-input checks cover overlapping/reversed wheel events, drag then zoom, reset, file changes, menu shader coexistence, link cursor and image/video cleanup. Source-image capture was compared pixel-for-pixel with the fixture.

Image zoom does not rebuild static chrome. Window dimensions/DPI and explicit drawer/mode changes still update layout. Never paint the configured canvas RGB into MAIN: it would acquire the photo's input ICC transform. MAIN samples the photo without modifying its original alpha. PREOUTPUT applies subpixel coverage to the color-managed RGBA and supplies four components for libplacebo's native background blend. Opaque and transparent images share this path; changing files no longer changes a static shader alpha-mode parameter while an old frame is visible. Both hooks consume the same camera uniforms and frame-derived source dimensions before output rotation. The renderer supplies the background inside and outside the viewport. An ASS matte following delayed bounds can cover the moving image and must not be used in image mode.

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
GPU pages. Source pyramids use RAM up to 512 MiB and one quarter of available RAM;
larger sources use exact disk tiles with a 128 MiB CPU LRU. `image-disk-store.h`
reuses complete caches on reopen, bounds disk use to 32 GiB, protects active
readers from eviction, serializes construction, and atomically publishes files.
Original working samples and linear mip arithmetic are identical in both paths;
no whole-file memory mapping or reduced replacement source is used.
Images fitting the 512 MiB GPU page budget are fully pinned; large sources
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

File handoff retains the previous tiled renderer and geometry after parking its
producer. `on_preloaded` is a decoder boundary, not a presented-frame boundary:
removing the tile shader there exposes the last 1024x1025 transport atlas as a
folded photograph. A generated hybrid shader keeps MAIN intact, saves the tile
reconstruction as VIEWER_TILED, and dispatches between it and the ordinary image
transform using the current GPU frame's dimensions and magic signature. Both
paths must live in one shader file: libplacebo SAVE/BIND intermediates are local
to that hook object. Native uniforms have a separate `native_` namespace, so
preparing the next photo cannot distort the outgoing tile image. PREOUTPUT uses
frame-local metadata to bypass duplicate native coverage on tile output; normal
photos retain native color management and output-space canvas coverage. Compute
the output footprint before branching and use the affine UV derivative directly:
D3D11 cannot differentiate coordinates dependent on UAV loads.

The hybrid stays installed for ordinary images. Generated files are immutable,
with at most four retained renderer entries and shutdown cleanup. A native-only
shader rejects transport packets instead of exposing raw bytes. Uploads still
reject other workers' instance tokens; signature and coordinates alone cannot
distinguish two sources. Supported TIFF composites use this path at all
dimensions, avoiding a native/tiled handoff merely because adjacent images straddle
16000 pixels. Small unsupported TIFF layouts keep native decoding. Actual adjacent
frame regression and limits are recorded in the [packet handoff report](../task-records/2026-11-23-image-packet-handoff.md).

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

## UI cadence and first-frame latency

Directory discovery must not defer the initial `on_load` hook. Disable native
autocreation for that file, query Explorer asynchronously, and append/reorder the
existing singleton only if it still identifies the original source. Adapters
honor `playlist-discovery-pending`; timeout and cancellation clear it. Loading the
decoder and discovering navigation order can proceed independently.

Audio UI animation uses an absolute deadline clock, skipping missed slots rather
than accumulating render-time drift. Bitmap/ASS updates use bounded asynchronous
packets (at most one outstanding). Each bitmap owns an immutable copy until its
command callback completes; never queue pointers into next frame's writable
surfaces. This is submission batching, not an atomic presentation guarantee.

Playlist thumbnails cache finished pixels by render key across visible slots,
with an 8 MiB LRU budget. Moving to another row must not resample all visible
covers. The atlas copies nonoverlapping premultiplied rows and clips to its own
viewport. Progress bars reuse identical coverage scanlines. Cover extraction
runs at most two jobs with one decoder/filter thread each, independently of the
metadata probe limit. Cancellation discards queued work and suppresses stale
callbacks; running jobs finish and release their slots.

Measure whole ticks and fresh scene updates, not just render construction time
or DXGI Present calls (which can present the same scene repeatedly). Pixel and
queue ownership checks live in `tests/audio-raster.lua`; run after generating
synthetic fixtures with `tests/ui-scrolling.py`. Results and measurement limits:
[UI performance audit](../task-records/2026-11-23-ui-performance.md).

Static scroll contours and the video header gradient retain exact ASS fragments;
animation should not reconstruct stationary decoration. Audio animation clocks
are stopped outside audio mode. Image preloading still establishes final window
geometry/margins/camera uniforms synchronously, but schedules ASS preparation on
the next script turn so GPU initialization can start independently.

GPU shader programs persist under `cache/gpu`. Audio's generated gradient BMPs
use a versioned, deterministic four-entry disk cache (~49 MiB), with atomic
publication and an open reader protecting the selected entry from eviction.
Locked entries are retried during later trimming. Cache hits retain identical
pixels and load the small contrast grid directly; invalid entries regenerate.
Neither cache changes media decoding, ICC or HDR policy. The independent pixel
oracle and concurrency regression are in `tests/audio-theme-cache.py`; the
numeric startup/cadence harness is `tests/ui-performance.py`. Seed the current
render generation before input: counting an old idle layout as the first moving
frame incorrectly reports a long stall and understates frame rate.

## Scroll boundary contract

All scrollable surfaces must indicate hidden content with an edge shadow or
content-opacity fade. Clip at the fixed header/search/card boundary; put breathing
space inside the scrolling content rather than between the header and clip.
Opaque overflow cues follow the displayed position and disappear at the relevant
endpoint. Transparent video information keeps a soft boundary for text shadows
even at rest, with initial padding keeping the first row readable; never paint a
solid separator across its translucent background. Lyrics use actual first/last
row extents instead of permanently enabling both fades.

Audio information clips at its header separator (51 logical pixels) and ends at
the spectrum card. Playlist content has the same separator style below its search
region. Both have overflow shadows. Playlist native artwork renders above ASS,
so its atlas applies an edge shadow too; alpha and interior pixels are unchanged.
Image information clips immediately below its fixed header. EQ and context menu
retain their existing edge shadows; context-menu offsets are converted from rows
to pixels before applying the shared half-pixel endpoint tolerance. Console
selectors show overflow cues for all selectable lists, based on fractional current
position rather than target row or extra prerendered rows.

Persistent rules: `../.cursor/rules/scroll-boundaries.mdc`, referenced by root
`AGENTS.md`. Validate top/middle/bottom/no-overflow, reverse scrolling, resize and
DPI; check native art, ASS glyph shadows, selection and hit regions together.
`tests/audio-raster.lua` covers all four artwork-edge combinations, unchanged
alpha/interior pixels and endpoint cue removal. `tests/ui-scrolling.py` exercises
audio information/list/EQ, image/video information and selectors. The 2026-11-23
boundary update passed these checks and `tests/ui-style.lua`; warmed synthetic
cadence measured 58.31 scene updates/s, 4.065 ms median whole tick, 17.25 ms p90
update interval. These checks do not establish every rendered pixel on every
monitor/DPI, nor do they read the user's private media.

Follow-up: playlist height previously subtracted 112s while its top offset was
102s, leaving a fixed 10s white strip below its clipping/shadow boundary. Derive
height from `pane.y + pane.h - clip.y` instead. The 12s horizontal gutter exceeds
the 11s corner radius; keep row clips, native artwork, hit regions and the shadow
inside this gutter to avoid painting outside the bottom corners.
`tests/playlist-bottom-edge.py` checks actual isolated-window pixels with synthetic
audio at two window sizes: zero boundary gap, overflow bottom #CCCCCC, settled
end #F8F8F8, and dark exterior corner. Passed at 200% DPI; other DPI environments
remain unverified. This catches the white strip missed by the earlier tests.

Audio panel shadows now span the full panel width with vertical-only attenuation.
The cached ASS fragment uses a scale-4 vector clip matching the rounded card;
content retains its horizontal gutter independently. Top shadow pixels must reach
both side edges; bottom shadows must retain the corner silhouette. The actual
window regression also samples both top side edges to prevent lateral gaps.


## 图片格式与 SVG 动态清晰度（2026-11-23）

追加的 32 个图片扩展名使注册表达到 104 项（含别名，不代表 104 种编码）。
DDS/JPEG-LS/XWD/SGI 通过无扩展名字节流交给原生解码器；TARGA/HDP
复用 FreeImage。IFF/LBM、FITS 使用静态图片转换适配器，避免其容器被 mpv
当作视频。GEM/IMG、Alias/BRender PIX、Pictor PIC 按内容头及解码校验选路；
GEM 与 Alias PIX 额外校验压缩包、行及像素完整性，拒绝解码器原本可能接受的截断半张图。
RAW 后缀提示集中在 `windows/camera-raw-extensions.conf`，已知签名优先。
FITS 只显示首个图像 HDU，使用底层默认强度映射及 16 位传输，不是科学数据编辑器。
`tests/extra-picture-formats.py` 覆盖像素、伪装后缀、播放器图片模式和缩略图；
RAW 合成 DNG 回归覆盖新增 16 个相机别名，尚非所有相机真实样本的兼容证明。

新增图片格式统一接入 `viewer-media-source`，不在播放、缩略图、列表中各自
重写解码。TBI 等别名按实际字节识别；PDF/OFD 文档阅读不在本轮范围内，
AI 的内部 PDF 兼容数据仍作为 Illustrator 图片处理。完整格式、版本限制及
回归入口见 [MEDIA-SOURCES.md](MEDIA-SOURCES.md#picture-format-expansion-2026-11-23)。

SVG 使用独立运行库的 `viewer-vector-worker`，复用现有图像瓦片协议和帧代际
校验。每个缩放层直接重绘向量区域，不放大固定 4096 像素预览。虚拟最高层
长边上限 524288 像素；窗口尺寸和 100% 使用 SVG 原始尺寸，缩放上限禁止超过
最高层可提供的屏幕像素密度。大 viewBox 坐标先归一到有限设备坐标；不能以
全尺寸栅格化巨图、单独异步遮罩或解除颜色管理代替局部向量渲染。

回归必须包含巨大 viewBox、原始尺寸下不可分辨的细线、连续正反向缩放、
最高允许倍率、SVG 与普通图片切换、真实窗口像素及缩略图。复杂滤镜和字体
仍需更多样例覆盖；首帧或文件扩展名匹配不代表完整格式兼容。


## Performance audit: navigation and operation feedback (2026-11-23)

Synthetic 960x640 PNGs, 45 navigation inputs at 30/s, sampled from the actual
window center: stock mpv produced 40–44 color transitions; the full configuration
initially produced 8–18. Disabling viewer-ui alone produced 39; bypassing its
on_preloaded hook produced 38. Avoid attributing this to decoder throughput or
all of ASS without further measurement. These captures sample visible changes,
not every physical display refresh; runs vary and are not a 224 images/s claim.

Image-position counting previously reopened every playlist member on every
playlist notification. Cache content-based classification for retained members,
refresh the current file on file-loaded, and discard removed entries. Image
preload uses observed canvas dimensions, initializes the new camera before
layout, and avoids setting unchanged GPU geometry/uniforms. The targeted run
improved to 26 visible transitions vs stock 41; the remaining gap is unresolved.

Audio list scene generation measured ~60 Hz / 4 ms per update. PrintWindow
sampling at 1600x1000 took roughly 47–110 ms between samples, so it cannot prove
physical drawer FPS. A PresentMon/ETW trace remains necessary before concluding
whether these drawers are GPU-, composition-, or scheduling-bound. Do not call
script scene cadence presented frame rate.

viewer-feedback exposes operation-start(id,label) / operation-end(id,message).
After 2.5 seconds, pending operations show a persistent notice; terminal events
clear it. Folder scanning and native media loading are connected. Existing scan
success/failure notices are retained. New asynchronous operations should use
this lifecycle; not all existing subprocess features are yet connected.
Regression: operation-feedback.py checks delayed appearance, persistence and
completion. image-tile-interaction.py passed with no interaction uploads after
camera changes. Navigation and drawer sampling scripts use only synthetic data.


## Held navigation and folder feedback (2026-11-24)

Repeated image adjacent commands previously replaced the active load before it
could present, allowing filename/index changes with a frozen old frame. The
playback owner now keeps the latest requested destination and lets an in-flight
load reach playback-restart plus one display interval before advancing. This
bounds pending state to one destination, rather than replaying all repeats after
key release. Explicit external navigation clears pending adjacent intent.
This fixes presentation starvation, not the remaining decoder/UI throughput gap.

Folder flattening displays a persistent processing notice immediately. The
append phase yields every 4 ms and suppresses repeated image-position statistics
until playlist-rebuilding ends. Current entry/decoder is preserved. A synthetic
30-directory / 901-image test measured 47 ms notice appearance and 1282 ms total;
real slow disks and inaccessible directories will differ. Existing image/video/
audio DFS, current-state preservation and mixed-filter regressions passed.
Held RIGHT at configured 120 Hz produced 32 captured image transitions over a
2-second run, instead of remaining frozen. PrintWindow sampling limits measured
rate; this is not a claim of 120 decoded or physically presented images/s.
Tests: navigation-held-key.py, navigation-keydown.py, flatten-large-feedback.py,
flatten-playlist.py. Existing players must be restarted to load updated scripts.


## GIF in the image viewer (2026-11-24)

GIF classification uses the decoded GIF container and GIF video codec, never the
filename suffix. Animated GIF enters the same image chrome, camera/zoom/pan,
folder navigation and metadata paths as ordinary pictures; ModernZ video OSC
remains hidden. GIF frames continue to decode and loop. A compact image-viewer
bar provides pause/play and exact time seeking by click. It is hidden while the
information drawer is open and removed for ordinary still images. Controls
refresh at 10 Hz independently of GIF frame timing. The progress bar currently
supports click-to-seek, not drag scrubbing.

`tests/gif-image-viewer.py` opens actual GIF bytes under a PNG suffix, verifies
image mode, advancing animation time, looping, pause button, timeline click and
image zoom, then switches to PNG bytes under a GIF suffix and checks removal of
animation controls. All passed. No GIF frames are converted into a still preview.


### GIF timeline placement and interaction (2026-11-25)

The GIF timeline now sits flush with the image titlebar bottom, or client top
in fullscreen, without a separate background panel or play/pause buttons.
Its 2-pixel track becomes 4 pixels with a round thumb on hover/drag (DPI scaled).
A canvas click toggles pause; image dragging remains pan. Timeline drag captures
horizontal movement outside the hit strip, seeks exactly, temporarily pauses,
and restores the prior pause state on release/cancel/focus loss. Drawer content
and scroll shadows are unchanged. Tests cover canvas pause, drag from 20% to
70%, hover state, fullscreen top placement and leaving GIF for a still image.


GIF canvas single-click pause waits for input-doubleclick-time plus 20 ms before
committing. A double-click cancels the pending pause before fullscreen changes;
source changes, focus loss and timeline dragging also cancel pending clicks.
This intentionally adds the double-click discrimination delay to single-click
pause rather than briefly pausing and undoing it. gif-doubleclick.py verifies
playing/paused state across both fullscreen directions and retained single-click
pause. gif-image-viewer.py drag/seek/hover regression also passes.

Flatten submenu regression: `tests/flatten-playlist.py` exercises parent traversal,
scope switching and disabling for image/video/audio while asserting unchanged
current playlist ID, load-event count, pause, playback time and image camera.
The production-player run also passed Explorer descending DFS and mixed-media
filter cases. Fixtures are synthetic; private user directories were not scanned.

Context menus use adjacent cascading panels instead of replacing the parent.
Submenus open only on an explicit parent click (or keyboard Right/Enter).
Hover changes selection without opening, closing or switching panels. Clicking
an expanded parent closes its child; pointer departure and re-entry preserve the
current expanded state. A leaf action
closes the whole chain before execution. Right/Enter enter a submenu, Left returns,
and Escape closes the chain. Each panel owns its smooth scrolling, clipping and
overflow shadows. Layout fits the chain inside the client area, opening left
when the right edge lacks space; submenu surfaces are opaque charcoal over the
parent's existing glass implementation. `tests/menu-cascade.py` checks the real
player's pointer state transitions, leaf execution, keyboard and scroll behavior
using synthetic media. OS-level visual comparisons across all DPI settings remain
manual verification; layout assertions alone do not establish pixel appearance.

Feedback notices have independent keyed lifetimes in `viewer-feedback.lua`.
`operation-start(id,label,delay)` schedules a persistent notice (default delay
2.5 seconds); only `operation-end(id,message)` ends that operation. Completion,
failure or cancellation replaces its existing slot atomically and expires after
2.2 seconds, without replaying the entrance animation. Concurrent operations stay
above ordinary notices; unrelated toasts and speed boost never erase them.
`toast(text,duration,id)` accepts seconds or `persistent`; `toast-dismiss(id)`
explicitly removes a named notice. Unnamed toasts receive unique IDs and expire
independently. `user-data/viewer/toasts` exposes the list; the legacy `toast`
property mirrors its first entry. Stable persistent notices stop the render timer.
Playlist scanning explicitly owns start and end messages rather than relying on
a property observer that could clear the notice before the result arrived.
Regression: `tests/feedback-list.py` covers simultaneous operations, ordinary
expiry, completion replacement, delayed cancellation and manual dismissal in an
isolated real player. The 901-file synthetic flatten test measured 63 ms to the
notice and 1282 ms to completion, retaining the current source.

Keyboard policy: `input-builtin-bindings=no` disables mpv's native default table
without disabling script-provided viewer bindings. Keep `input-default-bindings`
enabled so our `mp.add_key_binding` registrations continue to work. `input.conf`
explicitly binds `/` to `commands/open` and Ctrl+W to quit. Escape retains the
viewer hierarchy (close menu/panel, leave fullscreen, then quit). Native q/Q,
backtick, color adjustments, speed keys, paste/load and other defaults are no
longer inherited. Existing viewer bindings, including its zoom overrides, remain.
Console editing and focused search/menu controls retain their contextual keys.
`tests/custom-keybindings.py` verifies image/video/audio runtime bindings,
inactive legacy keys, slash console opening, custom menu and Escape/Ctrl+W exit.

Console modality must not disable window chrome. While the command console is
open, image/video `viewer-ui.lua` retains mouse handling over its three visible
window buttons; audio `viewer-audio.lua` uses a chrome-only binding state for
minimize/maximize/restore/close. Other viewer controls remain inactive so console
input is preserved. A pressed chrome button keeps release handling until the
pointer is released; dragging off cancels the action. Regression
`tests/console-window-close.py` uses synthetic image/video/audio windows to verify
console-open close clicks and drag-off cancellation, without pressing Escape.

Command console canvas policy: command input uses the image shader's top/bottom
margins, so windowed images reserve both chrome bars and fullscreen images use
the full canvas. Audio publishes `content_top`/`content_bottom` from its actual
layout; console input and log clipping use those bounds rather than guessed
footer sizes. Audio command overlays use z=6000 and a black gradient from dark
at the canvas bottom to fully transparent upward, without shading the footer.
Only changed canvas bounds trigger a redraw from audio layout notifications.
Video opening its detail panel closes command input. Audio SPACE toggles pause
in normal viewer mode; search/console text-entry retains ownership of spaces.
`tests/console-canvas.py` checks windowed/fullscreen image bounds, video info
closure, audio layer ordering and space handling. Real-window synthetic audio
pixel checks verify a darker lower canvas with unchanged pixels above the fade
and in the footer. This run covered the current desktop DPI; other DPI settings
and all long console-history scroll states have not been visually rechecked.

Console localization is presentation-only in `viewer-console-language.lua`:
translate built-in command help headings/instructions, optional/type annotations,
known parser diagnostics, selection prompts and copy confirmations. Keep command,
argument and property identifiers, completion candidates, user input/history,
paths and arbitrary engine/plugin output unchanged. Help/error translation is
restricted to the built-in commands log and recognized message shapes; unfamiliar
diagnostics remain original text. `tests/console-language.py` observes real console
render output for help/seek/error and verifies an unchanged `set pause no` command
executes. The source help templates were checked against this mpv executable's
embedded commands.lua, not a different upstream version.

Console startup diagnostics are queued by the embedded commands script using
`silent:terminal-default`, then shown when the console opens. Localize recognized
`[cplayer]` track labels (Image/Video/Audio/Subs), VO/AO headings and the hardware
decoder announcement; preserve markers, --vid/--aid/--sid, codec names, dimensions,
backend names and all payload values. The displayed source is 播放器/cplayer.
The console language regression checks actual initial image/VO display plus
synthetic video/audio output messages and unchanged unrecognized log text.

## 命令候选与窗口状态一致性（2026-11-25）

命令候选由 `viewer-command-help.lua` 生成，每个候选一行，三列为命令、
中文解释、参数结构。当前二进制的 87 条命令均有中文说明，参数名、类型、
可选性直接读取 `command-list`，不翻译实际命令和字段。Tab/Shift+Tab 保留
原插入语义；属性值、路径候选继续使用原补全逻辑。候选最多显示八行，
跟随选中项翻页，有隐藏行的方向显示溢出阴影；日志单独位于候选上方。
回归：`tests/command-completions.py`、`console-language.py`、`console-canvas.py`。

### 已落实的窗口约束

- 最小化收到的 `WM_SIZE/SIZE_MINIMIZED` 尺寸不是可绘制视口。实测曾收到
  314×50；将它交给 VO 会产生低分辨率旧画面，恢复时文字和图形被放大。
  `viewer-window-guard.c/.dll` 保留状态消息但将尺寸替换为最后一个非最小化
  客户区尺寸。窗口线程只运行原生代码，模块在进程期间固定，安装有互斥保护。
  用 `script-modules/build-window-guard.ps1` 重建，不能只分发 Lua 而遗漏 DLL。
- `viewer-viewport.lua` 统一检查最小化状态、有效尺寸与真实 GetClientRect。
  UI、音频、菜单、反馈和命令行使用它，避免各处接受暂态视口。
  ASS 分辨率可使用逻辑单位，提交时取整；不能把逻辑单位当实际像素去比较。
- 音频唱片、唱臂、控件、进度的 ASS 片段先缓存，四部分尺寸一致才作为
  一个 overlay 提交。位图缓冲保持不可变，回调完成前不复用；正常调用端
  最多允许一组未完成提交。位图命令与 ASS 仍不是 GPU 原子事务。
- 不因最小化/恢复重新执行图片 reset。音频尺寸策略由 audio-window 管理，
  去除 osd-dimensions 驱动的重复 fit 和另一处启动延迟 fit；过期的全屏退出
  请求不能在后来重新最大化窗口。

### 未解决的渲染层边界：不能声明全部修复

窗口尺寸、Lua 布局、mpv OSD 命令、VO 和 DWM 是不同步的。
在提交前确认尺寸一致，不能保证实际 Present 时尺寸仍相同。
Windows Graphics Capture 在合成音频的最大化、还原、退出全屏时仍捕获到
旧场景按新宽高显示的瞬间帧。`res_x=0` 只把某些拉伸变成裁切；
DirectComposition、Vulkan、关闭 D3D11 flip 的重复测试也未全部通过。
这些实验设置均未保留；不能用某一轮通过宣称解决。

后续必须在能控制最终提交的渲染层建立以下契约，而不是继续加 Lua 延时：
1. 场景包含媒体身份、视口尺寸/DPI、布局版本和不可变资源引用，作为一包提交。
2. 窗口尺寸只由一个所有者变更；渲染线程核对场景版本与实际 backbuffer，
   同步选择/生成匹配场景，再提交，禁止独立部件跨版本组合。
3. 首次窗口显示与恢复都以匹配帧就绪为条件，不能靠固定毫秒计时。
4. 所有新增 UI 和媒体后端必须遵循上述契约，并运行窗口捕获回归。

当前仓库以 mpv.exe + 独立 Lua 脚本为主，没有已实现的原子 resize/scene
接口。落实这份契约需要 mpv/VO 侧接口扩展或受控的 libmpv 窗口宿主；
本次没有完成该接口，不把这份设计当成已经实现。

### 验证方法与边界

`tests/window-compositor-transitions.py` 用 Windows Graphics Capture 按测试
进程 HWND 捕获，仅使用合成素材，不捕获整个桌面。依赖 windows-capture
2.0.1，可隔离安装到 `cache/runtime/capture-tools`。它验证白色 UI 占比及
唱片比例；异常比例也可能表示被裁切，失败图须人工区分。
`audio --minimize-only` 可单独验证最小化路径；完整矩阵目前保留失败，
不得删除断言或放宽阈值以制造通过结果。

`tests/window-scene-transitions.py` 是较低密度 PrintWindow 检查；
PrintWindow 在 DirectComposition 下与实际合成结果可能不同，不能代替 WGC。
屏幕矩形截取也不适合窗口动画：GetClientRect 已是最终位置，但 DWM 仍在
运动，矩形内可能包含其他应用，因此不用于窗口状态回归。

本轮通过命令补全、中文日志、命令行画布/渐变与关闭按钮检查，音频栅格
45 组精确像素及缓冲所有权检查、滚动边界/反向滚动检查；最小化专项 WGC
采样 70 帧通过。完整矩阵中图片 214 帧、视频 221 帧通过，音频仍失败。
启动与图片切换另外使用 `image-window-transition.py`，10 种合成普通、旋转、
透明、长 PNG/PSD/PSB/TIFF、宽图启动及 16 次往返切换通过。有限采样不能证明每一次扫描输出均无误；
不同显卡、跨屏 DPI、HDR、远程桌面以及真实用户媒体未验证。
