# Adapter categories and playlist regression

Completed the user's request to support audio/video/image adapters and fix NCM
singleton playlists, preserving the existing dirty workspace. No registry writes
or Explorer restart. Existing user players were not stopped.

## Causes

1. `*-exts-append=a,b,c` appends a single comma-containing extension. Runtime
   inspection confirmed the audio list contained `"aif,...,ncm"`, not `ncm`.
   Changed configured lists to `*-exts-add`; adapters are registered from their
   manifest at script startup.
2. Even with the correct extension registered, NCM still opened alone: replacing
   `stream-open-filename` with the local HTTP resource loses mpv's local-directory
   discovery. The generic owner now expands an eligible direct singleton before
   substitution, using original identity, category and actual directory policy.
3. Prior NCM playback tests explicitly disabled auto-playlists. They verified
   decoding/UI but missed the Explorer/command-line auto-discovery boundary.
4. The old adapter manifest had only a label and the native factory always made
   NcmSource. It was not yet a complete multi-category adapter registry.
5. Additional coupling found: audio probing removed non-audio entries from the
   native playlist; video health scanning opened original wrapper bytes. Fixed
   both. The health scanner's Icaros FFmpeg build also lacks HTTP support; new
   bounded WinHTTP byte reader and custom AVIO solve this without staging files.

## Changes

- Manifest schema: extension = audio/video/image | decoder id | display label.
  Lua/native parser validation, explicit decoder factory dispatch, generic
  `/media` endpoint (legacy suffix remains compatible). Test passthrough factory
  is compile-time guarded and absent from production.
- Source identity remains original; all decoding consumers resolve input through
  the common contract. Actual tracks determine image/video/audio presentation.
- Directory discovery honors same/filter/no, current item/order and explicit
  playlist provenance. Shuffle/loop/UI navigation stay with their existing owner.
- Audio UI displays mixed entries without modifying the user's native playlist.
- Format exporter probes the real mpv configuration and registry instead of
  guessing configuration syntax. Effective categories total 127 extensions:
  image 39, video 54, audio 34.
- Native worker uses shared registry/category info; health scanner uses seekable
  in-memory input even with a network-disabled FFmpeg runtime.
- Rebuilt media-source.exe, cover-worker.exe, decode-scan-v3.exe. Media-source
  build now swaps a newly built image; a running old image is retired without
  terminating its owner, then removed when no longer locked. Old retired image
  from this turn was removed after the user player had exited on its own.
- Contract and extension workflow documented in portable_config/MEDIA-SOURCES.md.

## Verification

All five persisted reports have passed=true:

- playlist-report.json: command-line opening each of NCM/MP3/NCM, three-entry
  mixed playlist, default shuffle, natural order, UI next/previous, seek, EOF
  advance, explicit singleton M3U, autocreate=no.
- categories/report.json: isolated test decoder with video and image categories;
  real MP4/PNG decode, original identity, same-category discovery, next file,
  video seek, spectrum and completed decode-health scan; explicit mixed M3U
  preservation and filter across all categories. No Lua errors in these runs.
- sample/source-report.json: supplied NCM SHA256 unchanged, independent reference
  payload checks, concurrent ranges, MP3/FLAC metadata and decoded PCM after seek,
  malformed input handling. Helper startup 22 ms; ffprobe about 38 ms.
- sample/player-report.json: real supplied NCM cover/LRC/metadata, full-config UI,
  spectrum and seeking parity, rapid changes, inner MP3/FLAC and helper cleanup.
  Cold audio-params availability 213 ms; first detail-spectrum ready 298 ms.
- sample/shell-report.json: fresh-identity native cover worker paths for NCM,
  MP3, FLAC-in-NCM; audio classification and cover parity. Requires unsandboxed
  read access to registered FFmpeg paths. Existing caches are not proof of new
  worker correctness; the test now copies fixtures before checking.

Also: Lua syntax 0 failures; native healthy/corrupt MPEG2 decode-health test
passed (100 healthy frames, 27 corruption events in damaged fixture); generated
format-list export passed. Production media-source compiled with warnings enabled.

## Test/deployment notes

- `adapter-categories.py` creates an isolated configuration and compiles a
  test-only source service. It never changes production registry declarations.
- Test media copies, reference MP3/FLAC, synthetic files, isolated config and
  the temporary retired helper have been removed. Reports/screenshots and normal
  project caches remain. Source samples on the Desktop were read-only.
- An early exporter quit during script initialization left its mpv.com child
  alive. Export now uses mpv.exe, disables the window and defers quit briefly.
  PID 51864 was confirmed by its exact export-media-formats.lua command line and
  terminated; no user player was targeted.
- Existing playback sessions keep loaded scripts. Reopening a file in a new
  player process uses these changes.
- Future adapters must expose standard media bytes understood by each decoder,
  preserve random access and metadata, and pass category/playlist plus their
  own format-specific regressions. This is an extension contract, not a promise
  that arbitrary future features can bypass the contract and still work.
