"""Export only known upstream edits against the pinned pristine source.

Canonical new modules live outside the cache and are copied by integrate-core.
This command neither builds nor deploys anything.
"""
from pathlib import Path
import difflib

ROOT = Path(__file__).resolve().parents[2]
CACHE = ROOT / 'portable_config/cache/native-build'
FILES = '''common/global.h meson.build player/command.c player/loadfile.c
player/video.c sub/osd.c sub/osd.h sub/osd_libass.c video/out/vo.h
video/out/vo_gpu_next.c video/out/w32_common.c video/out/w32_common.h
video/out/gpu/context.h video/out/d3d11/context.c
video/out/gpu/d3d11_helpers.c video/out/gpu/d3d11_helpers.h
options/options.h options/options.c video/out/gpu_next/context.c
video/out/d3d11/context.h'''.split()

def main():
    chunks = []
    for name in FILES:
        old = (CACHE/'mpv-baseline-source'/name).read_text(encoding='utf8')
        new = (CACHE/'mpv-source'/name).read_text(encoding='utf8')
        chunks.extend(difflib.unified_diff(old.splitlines(True), new.splitlines(True),
                      fromfile='a/'+name, tofile='b/'+name))
    (ROOT/'native/mpv/patches/scene-core.patch').write_text(
        ''.join(chunks), encoding='utf8', newline='\n')
    print('Exported pinned upstream changes; no executable deployed')

if __name__ == '__main__':
    main()
