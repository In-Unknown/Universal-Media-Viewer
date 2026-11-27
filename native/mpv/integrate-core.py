"""Apply the fixed upstream patch and canonical native sources. No deployment."""
from pathlib import Path
import shutil, subprocess
ROOT=Path(__file__).resolve().parents[2]
SOURCE=ROOT/'portable_config/cache/native-build/mpv-source'

def main():
    patch=ROOT/'native/mpv/patches/scene-core.patch'
    directory=SOURCE.relative_to(ROOT).as_posix()
    command=['git','apply','--directory='+directory]
    check=subprocess.run(command+['--check',str(patch)],cwd=ROOT,capture_output=True)
    if check.returncode==0:
        subprocess.run(command+[str(patch)],cwd=ROOT,check=True)
    else:
        reverse=subprocess.run(command+['--reverse','--check',str(patch)],cwd=ROOT,capture_output=True)
        if reverse.returncode:raise RuntimeError('Core source differs from the pinned original and complete patch; refusing overwrite')
    bridge=ROOT/'native/mpv/bridge'
    for name in ('viewer_scene.c','viewer_scene.h'):
        shutil.copyfile(bridge/name,SOURCE/'misc'/name)
    for name,dest in [('scene_store','viewer_scene_store'),('frame_geometry','viewer_frame_geometry'),('window_state','viewer_window_state')]:
        for ext in ('.c','.h'):
            text=(ROOT/'native/presentation'/(name+ext)).read_text(encoding='utf8')
            (SOURCE/'misc'/(dest+ext)).write_text(text.replace('"'+name+'.h"','"'+dest+'.h"'),encoding='utf8',newline='\n')
    shutil.copyfile(bridge/'viewer_presenter.inc',SOURCE/'video/out/viewer_presenter.inc')
    shutil.copyfile(bridge/'viewer_window.inc',SOURCE/'video/out/viewer_window.inc')
    shutil.copyfile(bridge/'viewer_window_fit.h',SOURCE/'video/out/viewer_window_fit.h')
    for name in ('viewer_composition.cpp','viewer_composition.h'):
        shutil.copyfile(bridge/name,SOURCE/'video/out'/name)
    print('Native development core patch and owned modules installed; production executable untouched')
if __name__=='__main__':main()
