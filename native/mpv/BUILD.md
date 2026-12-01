# UMV 核心源码构建

完整播放器源码直接维护于 `src/core/`，包含 mpv 上游源码和 UMV 修改。
直接编辑并通过 Git 管理，不再下载核心源码、应用补丁或覆盖自有模块。
`source-lock.json` 的提交是上游来源；实际构建通过整棵源码树 SHA-256 记录版本。

```powershell
# 仅初次安装缺失依赖时使用
./native/mpv/prepare-core.ps1 -InstallDependencies
# 独立核心构建、验证和暂存
./native/mpv/build-core.ps1
python native/mpv/verify-runtime.py
python native/mpv/deploy-runtime.py
# 完整入口：增量编译、必要时验证、生成便携 ZIP 和安装 EXE
python release/build_release.py --version 0.2.1 --force
# 同时替换本机便携运行版
python release/deploy_local.py --version 0.2.1
```

编译目录：`build/native/core-scene-build/`；依赖闭包：
`build/native/core-scene-build-runtime/`；发布输入：`build/runtime/`。
核心生成物不纳入 Git，也不混入源码 ZIP。第三方依赖缓存仍位于忽略的
`portable_config/cache/native-build/`。图片后端、Shell 组件的独立构建入口仍在
`portable_config/windows/`；本次迁移完整播放器核心及根目录运行时，其他组件的历史预编译依赖尚未全面迁出。

MSYS2 defaults to `C:/msys64`; preparation/build accept `-Msys2`. Tests use the
Windows Python runtime with Pillow, NumPy and windows-capture 2.0.1. The capture
package can be isolated in `portable_config/cache/runtime/capture-tools`.
The maximized-work-area check drives the same `viewer-window-target` command as
the UI and compares the actual client rectangle with the selected monitor's
`rcWork` before and after restoring the window.
All test media are generated locally; captures target only each test's HWND.

`renderer-lock.json` pins libplacebo 7.371.0 to commit
`3330a515d62139259c26239014f286e233bd3a5c`, with archive SHA-256. This matches the
shipped renderer's API, but is not a claim of identical upstream build provenance.
MSYS2's 7.360.1 is **not suitable**: its PREOUTPUT path uses the previous shader
handle after a custom hook. The viewer canvas was black in both the unmodified
reference core and the first native build. 7.371 refreshes that handle. Keep the
image shader and ICC path unchanged; do not compensate by changing canvas colors.
Meson is passed an explicit local pkg-config path and its resolved version is
checked. The Vulkan generator uses the XML installed with the same MinGW headers.

`subtitle-lock.json` pins subrandr 1.4.0, its archive hash and Rust package version.
Cargo.lock pins its crates. This retains SRV3/YTT subtitles; the regular libass
subtitle renderer also remains available. Both libraries are installed only under
`cache/native-build/deps`, without overwriting the system libraries.

Builds run all 14 upstream core tests and stage the complete DLL dependency closure.
The runtime manifest records source tree, dependency versions and binary hashes.
The original and new runtimes differ in toolchain and FFmpeg build. The final
feature report only lacks `build-date` and Unix `libdl`; it includes subrandr again.
Do not interpret the manifest's `production_equivalent=false` as binary equivalence.

## Ownership boundary

Canonical sources are `src/core/`. Scene/store code lives in `src/core/misc/viewer_*`;
Win32/D3D11 adapters live in `src/core/video/out/viewer_*`.
`native/presentation/tests/` contains tests, not duplicate implementations.
`integrate-core.py` is now read-only; `refresh-patch.py` is retired.
No build reads the old mpv source cache.

- Win32 owns window lifetime, physical viewport, DPI and window mode. Lua requests
  geometry or a mode through core properties/`viewer-window-target`. Native mode
  does not install the old minimized-size window guard or run the audio-fit timer.
- Every media load has a monotonically increasing content epoch, including repeated
  loads of the same path. VO frames carry that epoch. A change flushes the
  libplacebo mixing queue before rendering another media item.
- Eight product renderers use `viewer-scene.lua`. ASS and BGRA updates are collected
  into producer snapshots. BGRA is copied into native owned memory before the Lua
  call returns; later commands only reference handles. The active root explicitly
  marks a completed layout. Empty registration cannot unlock first presentation.
- The native merger rejects stale geometry/content and requires both mode owners
  to join. It applies ASS and bitmaps together. Render option generations bracket
  the VO's option snapshot. Separate arbitrary external shader-option commands
  are **not** advertised as one atomic transaction (`shader-transaction=false`).
- The VO renders into an owned complete output texture. Up to three output slots
  are kept. A GPU fence/poll, not a Lua callback, determines when resources retire.
- On resize a replacement composition swapchain is created. The attached previous
  output remains alive with explicit uniform contain scaling. Complete output,
  swapchain and transform are committed together on the Win32 owner thread.
  The OS cannot reinterpret independent old layers at new width/height ratios.
- First show waits for a valid root scene and successful Present/DComp Commit.
  Minimized sizes are not render targets. Close invalidates the scene store,
  hides/destroys the native target, and drains GPU ownership without reverting to
  the old overlay path. No fixed timer is used as a readiness proof.

`--viewer-scenes=yes --gpu-api=d3d11` activates the integrated backend. The module
is inert on the original core or when disabled. Other GPU APIs cannot enable the
checked native presenter. Third-party visible overlays must use this transport;
legacy bypasses are rejected explicitly. Hidden ASS measurement remains supported.
DWM decoration policy is still separate; it does not own main-window geometry.

## Regression evidence (2026-11-25)

- Six deterministic scene-store groups, native window lifecycle tests and 14,641
  complete-frame containment/aspect cases passed.
- Actual native command/VO tests cover ASS/BGRA pixels, stale/incomplete rejection,
  A→B→A resize, repeated-file identity, hidden startup and bounded GPU ownership.
- Full production configuration passed image/video/audio startup and maximize,
  restore, fullscreen, exit fullscreen and immediate minimize/restore.
- Startup already maximized/fullscreen exposed exactly one client size each:
  3840×2080 and 3840×2160 on this host.
- The final WGC run examined 107 image, 131 video and 111 audio transition frames;
  another 120 frames covered repeated ordinary PNG ↔ 790×18901 tiled TIFF switches.
  No tested red-circle aspect or white-corruption assertion failed. WGC sampling
  does not prove every physical display scanout, and the oracle is intentionally
  limited to these measurable failure classes.
- Plain JPG and a same-byte JPG with a linear P3 ICC profile: old/new GPU canvas
  RGB **32,32,32**; old/new WGC canvas **49,49,49**. Interior samples match exactly:
  plain **69,95,120**, P3 **141,169,189**. The WGC/GPU difference is recorded without
  attributing it to HDR. Source ICC processing is retained.
- Native UI scrolling also passed audio playlist/current-row, reverse scrolling,
  hit regions, info/equalizer, video/image panels and the searchable menu tests.
  Seven intermediate drawer positions were observed; this is not a 60 fps claim.
- Command completion, forward/reverse overflow, console canvas/gradient and close
  input passed under the native backend. Audio lower-gradient pixels changed from
  (37,25,35) to (22,16,21); pixels above and in the footer stayed unchanged.

The final verifier records the executable and runtime-manifest hashes alongside
its completed tests in `core-scene-build-runtime/validation.json`. A build after
that invalidates the deployment gate. Do not relabel old test logs as new evidence.

## Deployment and recovery

The deploy script verifies the tested binary, all dependency hashes and retained
features, copies existing files to `.local-recovery/native-presentation`, installs
DLLs before the executable, and enables the two native settings last. It never
stops an existing player. A mapped image is renamed into recovery storage when
Windows permits that; its mapping stays valid for existing processes. If that is
not possible, deployment fails and rolls back. Rollback preserves replaced files
in the same archive:

```powershell
python native/mpv/deploy-runtime.py --rollback
```

Rollback first checks installed hashes, so it will not overwrite later user edits.
The deployment state records the exact backup path. Native DLLs are ignored in
Git because the pinned build reproduces them; the manifest lists every shipped
file. Source and configuration changes remain reviewable in Git.

Still unverified: other GPUs/drivers, Windows 10, mixed-DPI monitor moves, HDR/output
format changes, remote desktop, device removal and the user's private source files.
The implementation makes stale scene combinations rejectable at one ownership
boundary; it does not promise that every future code change or driver can never
introduce a new bug. New visible producers must join the same transport and tests.

Deployment on this host completed after verification. The actual root executable
also passed image (long TIFF), video and audio startup smoke tests with native
settings loaded from mpv.conf. Existing windows were left running. Recovery state:
`.local-recovery/native-presentation/current.json`. The pre-change baseline is
recorded by commits `a76fb29` and `674e52b`; new source changes remain reviewable.


## Continuous zoom regression follow-up

The first integrated runtime starved camera updates by requiring the UI scene's
render-option generation to equal the newest camera generation. Camera changes
also woke all eight Lua producers. That dependency has been removed: complete UI
layout validity follows window/content identity, while the VO validates its own
render-option snapshot. Static overlays remain reusable throughout zoom/pan.
The scene mutex is never held across Present/vsync or the DComp commit. A content
change during Present invalidates its acknowledgement while retaining a complete
old image; window geometry is still serialized by the Win32 owner.

The verifier now additionally runs `test-zoom-cadence.py` and
`test-info-switch-cadence.py`, and deployment requires their success. These measure
synthetic window pixels, with the original executable as the comparison. They
check continuous visible changes and information-panel replacement, not just
command delivery or callback cadence. `test-source-zoom.py <file>` is a separate
opt-in, numeric-only probe: no screen captures or image pixels are read by it.
The public status provides `presented_frames` and `presented_render_changes` for
this probe; those counts do not replace compositor-level pixel tests.

The final nine-test run passed on the corrected runtime. Effective synthetic
zoom changes/s: stock 53.27, native disabled 53.24, native enabled 53.25. Native
interval median/P95: 16.67/17.64 ms. Information-panel replacement median/worst:
68.11/86.00 ms (stock median 77.62 ms). WGC geometry tests isolate hardware input
and measure the largest connected red fixture, excluding unrelated red controls;
a deliberately stretched fixture still fails the unchanged distortion tolerance.
