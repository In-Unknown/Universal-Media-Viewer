Implementations now live in `src/core/misc/viewer_*`; this directory retains design notes and tests.

# Native scene protocol core

This is the portable C ownership/state core used by the Win32/D3D11 adapter in
`../../src/core/video/out/`. These modules themselves have no platform dependencies. Integration
and actual compositor evidence are documented in [BUILD.md](../mpv/BUILD.md); pure
unit tests alone are not evidence about displayed pixels.

`ps_store` is called serially by its owner. Workers enqueue messages carrying an
owning resource/frame reference; only the owner invokes the API. This core does
not provide internal locks. Retain/release adapters must not reenter the API.

The native owner sets a target containing monotonically increasing window and
content epochs, physical dimensions, DPI, and required component bits. Any
geometry/DPI change requires a new window epoch, including returning to a previous
size. Scene revisions increase monotonically for the lifetime of the store.
Changing either epoch invalidates queued/accepted scenes. Device reset advances a
separate device epoch so old GPU resources cannot become current again.

Scenes copy their descriptors and resource-handle arrays. Resource creation
requires retain/release callbacks and immediately acquires ownership of the
immutable payload. An adapter can wrap an mpv reference-counted object or a talloc
reference with these callbacks. No scene accepts an unretained pixel pointer.
Resource readiness does not select a scene: submit queues a complete candidate,
accept-ready promotes it only once all referenced resources are ready, and
frame-present records the checked presentation boundary separately. A pending
candidate does not replace an already accepted scene in the same target.

GPU frame tokens hold their immutable scene until the specified release fence
actually completes. Command completion is not a GPU fence. Fences use one
monotonic queue domain, including across device resets; the adapter must translate
device-local values if its device restarts its counter. Completion after window
closure or invalidation can retire resources but cannot publish a scene. A lost
device may be retired only after its adapter proves no GPU work still references
the resources. An abandoned completion leaks its GPU hold deliberately rather
than freeing memory still potentially used by the GPU.

The owner calls `ps_store_close()` before releasing its store reference. Resource
and frame tokens keep the closed store alive for late completion. Every acquired
resource/frame handle must be released. `ps_resource_payload()` is a borrowed,
read-only view whose lifetime is bounded by the caller's owning resource handle.

The adapter must enforce an actual window/VO commit protocol. In particular,
`ps_frame_present()` cannot prevent a later OS resize or default swapchain scaling
of an old surface. The presenter must serialize target application with scene
selection and enforce an explicit non-stretching fallback mapping. Required
component masks are native policy, not a completeness declaration trusted from a
Lua producer. The payload immutability contract also has to be enforced by the
adapter; C cannot detect outside mutation of an object supplied by the caller.

## Deterministic unit test

From repository root (PowerShell):

```powershell
$out = Join-Path $env:TEMP 'mpv-viewer-scene-store-test.exe'
& 'C:/msys64/mingw64/bin/gcc.exe' -std=c11 -Wall -Wextra -Werror -pedantic -O2 `
  -Isrc/core/misc src/core/misc/viewer_scene_store.c native/presentation/tests/scene_store_test.c -o $out
if ($LASTEXITCODE -ne 0) { throw 'Compilation failed' }
& $out
if ($LASTEXITCODE -ne 0) { throw 'Tests failed' }
```

Six groups cover pending resources, queued/accepted/presented separation,
incomplete and superseded scenes, A→B→A viewport changes, content identity,
out-of-order presentation, immutable descriptor copying, GPU-fence retirement,
device reset, late shutdown completion, foreign resources, and explicit owning
references. No media files, window tests, or renderer-parameter experiments are
used.
