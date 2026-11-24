"""Exercise the real Shell cover worker on synthetic external picture files."""
from pathlib import Path
import tempfile,subprocess,json,shutil
from PIL import Image
from player_session import ROOT
legacy=ROOT/'portable_config/cache/runtime/legacy-codecs-test'
formats=ROOT/'portable_config/cache/runtime/picture-formats'
raw=ROOT/'portable_config/cache/runtime/raw-camera-test'
svg=ROOT/'portable_config/cache/runtime/svg-dynamic/detail.svg'
fixtures=[legacy/('sample.'+x) for x in ['jng','mng','wap','pct','koa','cut','ska','wdp']]
fixtures += [legacy/'actual-jpeg.tbi',formats/'postscript.ai',formats/'pdf-compatible.ai',formats/'sample.wmf',formats/'sample.g3',raw/'synthetic.dng',svg]
results=[]
with tempfile.TemporaryDirectory(prefix='mpv-picture-oracle-') as directory:
 for index,source in enumerate(fixtures):
  assert source.exists(),'Run codec fixture tests first'
  path=Path(directory)/('fixture-'+str(index)+source.suffix);shutil.copyfile(source,path)
  result=subprocess.run([str(ROOT/'portable_config/windows/cover-worker.exe'),'--icon',str(path)],capture_output=True,timeout=45)
  assert result.returncode==0,'thumbnail failed: '+source.suffix
  icon=Path(result.stdout.decode('utf8'));assert icon.is_file()
  with Image.open(icon.with_suffix('.png')) as image:
   assert 0<image.width<=512 and 0<image.height<=512
   rgb=image.convert('RGB');pixel=rgb.getpixel((rgb.width//2,rgb.height//2))
   if source.suffix in ['.ai','.wmf']:assert pixel[0]>240 and pixel[1]<15 and pixel[2]<15,'thumbnail color changed'
  results.append(source.suffix)
print(json.dumps(dict(thumbnail_formats=results,real_cover_worker=True,ai_wmf_color_oracle=True)))
