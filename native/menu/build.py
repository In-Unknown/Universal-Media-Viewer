"""Build only the context-menu helper for source development."""
import hashlib,json,os,subprocess
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
SOURCE=ROOT/'portable_config/script-modules/viewer-menu-raster.c'
def build():
    digest=hashlib.sha256(SOURCE.read_bytes()).hexdigest()
    target=ROOT/'build/native/menu-dev'/digest[:16]/'viewer-menu-raster.dll'
    target.parent.mkdir(parents=True,exist_ok=True)
    if not target.is_file():
        compiler=Path(os.environ.get('MSYS2_ROOT','C:/msys64'))/'mingw64/bin/gcc.exe'
        subprocess.run([str(compiler),'-O2','-shared','-Wall','-Werror',str(SOURCE),'-lass','-lgdi32','-luser32','-ldwmapi','-o',str(target)],check=True)
    (ROOT/'build/menu-development.json').write_text(json.dumps({'source_sha256':digest,'dll':str(target.relative_to(ROOT))}),encoding='utf-8')
    return target
if __name__=='__main__':print(build())
