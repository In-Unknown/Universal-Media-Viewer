# Universal Media Viewer (UMV) for Windows

UMV is a free, open-source image viewer, video player and audio player for Windows x64. Open a Photoshop composite, inspect an OpenEXR render, zoom into a recording or play a music folder from File Explorer. UMV has no ads.

[Download the latest release](https://github.com/In-Unknown/Universal-Media-Viewer/releases/latest) · [中文使用指南](README.md) · [Supported file extensions](README.md#支持的格式)

![UMV displaying an SVG illustration, a video and an audio playlist](.docs/screenshots/umv-overview.webp)

## Choose a download

| File | How to use it |
| --- | --- |
| Windows installer (`*-setup.exe`) | Run the Chinese-language setup wizard. It downloads and verifies FFmpeg and ffprobe if the required versions are missing. You can turn off file association maintenance in the wizard. |
| Portable build (`*-portable.zip`) | Extract the entire ZIP to a writable folder and run `umv.exe`. FFmpeg and ffprobe are included for offline use. First launch registers file association maintenance for the current user. |

UMV integrates with File Explorer. Association maintenance can restore UMV as the handler for its supported formats. Both builds also suppress the Windows notification for newly installed apps that can open a file. This setting applies to all users and file types and is restored when the last UMV installation is removed.

## What you can open

| Media | What to try |
| --- | --- |
| Photos and artwork | Browse HEIC, AVIF, JPEG XL, TIFF and camera RAW files. Open a PSD or PSB to see its composite. Zoom into an SVG or a PDF-compatible Illustrator file to inspect vector detail. |
| Large OpenEXR renders | Open the whole image, then press `1` to inspect it at native resolution. The viewer can show details of images larger than a single GPU texture. |
| Video and screen recordings | Play MP4, MKV, MOV and WebM. Hold `Alt` and scroll to zoom under the pointer, then drag with the middle mouse button to pan. Step through frames from the context menu. |
| Music and recorded sound | Play FLAC, WAV, MP3 and other audio files. To check a quiet passage in a video, press `I` and watch the audio spectrum while it plays. |

The [full format list](README.md#支持的格式) covers 192 file extensions. UMV also checks file contents when opening media. Playback depends on the codecs inside each container.

## Contributors

**Project leadership and planning**　[@In-Unknown](https://github.com/In-Unknown) leads UMV’s design and development, sets the product direction, plans and prioritizes features, and defines acceptance criteria through hands-on use.

**AI assistants**　OpenAI GPT-6.2 Astra, OpenAI GPT-6 Astra and Anthropic Claude Opus 5.5.
