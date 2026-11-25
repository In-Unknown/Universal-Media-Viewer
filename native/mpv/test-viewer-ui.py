"""Reuse product UI regressions against the native runtime and synthetic inputs."""
import runpy, shutil, sys, wave
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/'portable_config/tests'))
import player_session
Base=player_session.Player
class NativePlayer(Base):
    def __init__(self,*args,**kwargs):
        kwargs['executable']=ROOT/'portable_config/cache/native-build/core-scene-build-runtime/mpv.exe'
        kwargs['extra_args']=['--viewer-scenes=yes','--gpu-api=d3d11',*kwargs.get('extra_args',[])]
        super().__init__(*args,**kwargs)
player_session.Player=NativePlayer
if '--scroll-only' in sys.argv:
    sys.argv=['ui-scrolling.py','--output',str(ROOT/'portable_config/cache/native-build/ui-scroll-test')]
    runpy.run_path(str(ROOT/'portable_config/tests/ui-scrolling.py'),run_name='__main__')
    sys.exit(0)
# These existing tests use a fixed synthetic fixture path. Never user media.
fixture=ROOT/'portable_config/cache/runtime/flatten-playlist';fixture.mkdir(parents=True,exist_ok=True)
media=ROOT/'portable_config/cache/native-build/viewer-scene-test/media'
for ext in ('png','mp4'):shutil.copyfile(media/('source.'+ext),fixture/('source.'+ext))
with wave.open(str(fixture/'source.wav'),'wb') as w:
    w.setnchannels(1);w.setsampwidth(2);w.setframerate(48000);w.writeframes(bytes(48000*2*8))
for test in ('command-completions','console-canvas','console-presentation','console-help','console-window-close'):
    runpy.run_path(str(ROOT/'portable_config/tests'/(test+'.py')),run_name='__main__')
print('PASS native command completion, console canvas/layering and close input',flush=True)
