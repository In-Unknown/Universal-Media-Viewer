# Content-based media routing (2026-11-23)

## Reproduction and causes

PNG renamed PSD/TIFF/NCM was routed to the corresponding wrapper reader by
extension. PNG renamed MP4 could decode correctly while the information panel
still claimed MP4. The tiled reader also selected EXR/TIFF by suffix, with a
non-EXR-to-TIFF default. These are separate from mpv's decoded-track mode policy.

The same class of problem affected video/audio analysis and covers. In a real
fixture, ffprobe interpreted MP3 with PNG artwork renamed `.png` as image2/PNG
(zero dimensions, invalid PNG signature), although mpv detected MP3 correctly.
Changing only the custom adapter lookup was insufficient.

## Implementation

- Lua and native clients share bounded content signatures in
  `windows/media-signatures.conf`. Actual signatures select wrapper and viewport
  readers; unknown content goes to ordinary decoder probing. Readers still
  validate content. Format labels use source content or decoded container/codec.
- Ordinary playback stays on its native local path. External analysis and covers
  use seekable, extension-free byte URLs. `RawSource` returns unchanged ordinary
  media bytes; genuine wrappers retain their existing adapters and validation.
  Decode-health, audio metadata/artwork and audio/video spectrum use this contract.
- New cover validation markers contain `content-routing-v2`. Pruning shares
  generation locks and skips recently published entries to avoid deleting `.kind`
  while another request completes. Cache migration retires old success/failure
  markers while retaining cached pixels; subsequent requests revalidate content.
- This installation also lacked PSD/PSB thumbnail hooks. The new targeted
  `install-shell.ps1 -ThumbnailExtensions psd,psb` mode repaired those hooks with
  registry backups, without changing default apps/UserChoice. The cache migration
  retired 568 obsolete markers. Explorer and existing user players were not stopped.
- A compatibility test exposed the video spectrum timer reading a temporarily
  absent path between playlist entries. It now stops pending analysis and hides
  that transient spectrum until a source exists.

## Verification

`tests/content-routing.py` passed all 31 valid cases and four rejected inputs:

- PNG renamed to PSD, PSB, TIFF, EXR, NCM, MP4, MP3, TS, BIN and without extension:
  native route, PNG label and identical measured center pixels. Generated cover
  pixels stay RGB (43,124,207).
- MP4 with audio and MP3 with attached PNG cover renamed to PNG/PSD/TIFF/EXR/NCM:
  correct playback mode, actual format and content-classified covers. MP4-as-PNG
  decode-health and spectrum pass; MP3-as-PNG artwork and spectrum pass.
- Genuine PSD/PSB/TIFF/EXR/NCM renamed to PNG/MP3: correct original-content reader.
- TypeScript text as TS/PSD and truncated PNG/NCM: no thumbnail accepted.
- Actual installed Windows `IShellItemImageFactory` thumbnail for PNG-as-PSD:
  RGB (43,124,207), matching original. No Lua errors in the main regression.

On the final run, warmed PNG rename switches completed in roughly 46–63 ms;
the first PNG load was 437 ms. These are isolated-player metadata-ready timings,
not cold double-click or OS-cache-independent guarantees.

`tests/image-composite-source.py` passed TIFF RAW/LZW/PackBits/Deflate, both TIFF
byte orders/BigTIFF, PSD/PSB RAW/RLE/ZIP/prediction and 16-bit prediction fixtures,
including exact pixels, preserved ICC bytes, byte ranges and malformed input
rejection. `tests/adapter-categories.py` uses real test-envelope signatures rather
than extension-only exceptions; it checks video/image adapter consumers and
directory/explicit playlist behavior. Its isolated configuration was updated to
the current taskbar DLL version.

Generated reports and fixtures live under ignored `portable_config/cache/runtime`.
Production media-source, cover-worker and image-worker binaries were rebuilt.

## Boundaries

Signatures are routing hints, not a replacement for media decoders. Directory
discovery still uses suffix hints for unknown content rather than fully probing
every neighboring file. Tests cover representative image/video/audio formats,
not every decoder and arbitrary corrupt document. The Windows PSD thumbnail path
was exercised; native Windows providers on other extensions may have their own
restrictions for misleading suffixes. Existing player processes must be reopened
to load new scripts; Explorer may require refreshing its folder view.
