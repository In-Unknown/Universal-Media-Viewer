"""Compare native/stock displayed pixels with an ICC-tagged lossless JPG copy.
Standard SDR is explicitly selected for this test only; source ICC stays enabled.
"""
import ctypes as c
import json, os, sys, time
from pathlib import Path
import numpy as np
from PIL import Image
ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/'portable_config/tests'))
sys.path.append(str(ROOT/'portable_config/cache/runtime/capture-tools'))
from player_session import Player
from window_capture import window
from windows_capture import WindowsCapture
out=ROOT/'portable_config/cache/native-build/scene-color-test';out.mkdir(parents=True,exist_ok=True)
class xyY(c.Structure):_fields_=[('x',c.c_double),('y',c.c_double),('Y',c.c_double)]
class Primaries(c.Structure):_fields_=[('r',xyY),('g',xyY),('b',xyY)]
with os.add_dll_directory('C:/msys64/mingw64/bin'):
    cms=c.CDLL('C:/msys64/mingw64/bin/liblcms2-2.dll')
cms.cmsBuildGamma.argtypes=[c.c_void_p,c.c_double];cms.cmsBuildGamma.restype=c.c_void_p
cms.cmsCreateRGBProfile.argtypes=[c.POINTER(xyY),c.POINTER(Primaries),c.POINTER(c.c_void_p)]
cms.cmsCreateRGBProfile.restype=c.c_void_p
cms.cmsSaveProfileToMem.argtypes=[c.c_void_p,c.c_void_p,c.POINTER(c.c_uint32)]
cms.cmsCloseProfile.argtypes=[c.c_void_p];cms.cmsFreeToneCurve.argtypes=[c.c_void_p]
curve=cms.cmsBuildGamma(None,1.0)
profile=cms.cmsCreateRGBProfile(c.byref(xyY(.3127,.3290,1)),
    c.byref(Primaries(xyY(.68,.32,1),xyY(.265,.69,1),xyY(.15,.06,1))),
    (c.c_void_p*3)(curve,curve,curve))
assert profile and curve
size=c.c_uint32();assert cms.cmsSaveProfileToMem(profile,None,c.byref(size))
buffer=c.create_string_buffer(size.value)
assert cms.cmsSaveProfileToMem(profile,buffer,c.byref(size))
icc=buffer.raw[:size.value];cms.cmsCloseProfile(profile);cms.cmsFreeToneCurve(curve)
Image.new('RGB',(320,200),(70,95,120)).save(out/'plain.jpg',quality=98,subsampling=0)
jpeg=(out/'plain.jpg').read_bytes();segment=b'ICC_PROFILE\0\x01\x01'+icc
(out/'p3.jpg').write_bytes(jpeg[:2]+b'\xff\xe2'+(len(segment)+2).to_bytes(2,'big')+segment+jpeg[2:])
report={}
builds=['stock','native']
if (ROOT/'portable_config/cache/native-build/core-reference-build-runtime/mpv.exe').is_file():
    builds.insert(1,'reference')
for build in builds:
    exe=ROOT/'mpv.exe' if build=='stock' else ROOT/('portable_config/cache/native-build/core-'+('reference' if build=='reference' else 'scene')+'-build-runtime/mpv.exe')
    state=ROOT/'.local-recovery/native-presentation/current.json'
    if build=='stock' and state.exists():
        deployed=json.loads(state.read_text())
        if deployed['active']:exe=ROOT/deployed['backup']/'mpv.exe'
    report[build]={}
    for name in ('plain','p3'):
        with Player(out/(build+'-'+name),geometry='800x600+20+20',executable=exe,extra_args=[
            '--gpu-api=d3d11','--target-trc=srgb','--target-prim=bt.709',
            '--target-peak=203','--icc-profile-auto=no','--dither-depth=no',
            *(['--viewer-scenes=yes'] if build=='native' else []),str(out/(name+'.jpg'))]) as p:
            p.wait(lambda:p.prop('user-data/viewer/mode')=='image')
            if build=='native':p.wait(lambda:p.cmd('viewer-scene-status')['window-shown'])
            p.wait(lambda:p.prop('glsl-shaders'))
            opts=p.prop('glsl-shader-opts') or {}
            prefix=next(k[:-len('auto_view')] for k in opts if k.endswith('/auto_view'))
            opts.update({prefix+'auto_view':'0',prefix+'span_x':'.4',prefix+'span_y':'.4',
                         prefix+'center_x':'.6',prefix+'center_y':'.45'})
            p.cmd('set_property','glsl-shader-opts',opts);time.sleep(.2)
            shot=out/(build+'-'+name+'-renderer.png')
            p.cmd('set_property','screenshot-sw',False)
            p.cmd('screenshot-to-file',str(shot),'window');p.wait(shot.exists)
            rendered=np.asarray(Image.open(shot).convert('RGB'))
            hwnd=p.wait(lambda:window(p.proc.pid));frames=[]
            capture=WindowsCapture(window_hwnd=hwnd,cursor_capture=False)
            @capture.event
            def on_frame_arrived(frame,control):
                if not frames:frames.append(frame.frame_buffer[:,:,:3][:,:,::-1].copy())
            @capture.event
            def on_closed():pass
            control=capture.start_free_threaded()
            try:p.wait(lambda:frames)
            finally:control.stop();control.wait()
            a=frames[0];h,w=a.shape[:2]
            samples=[a[h//2,15].tolist(),a[h//2,w-16].tolist()]
            inside=a[h//2,w//2].tolist()
            renderer_canvas=rendered[rendered.shape[0]//2,15].tolist()
            assert samples[0]==samples[1],(build,name,samples)
            report[build][name]=dict(canvas=samples,inside=inside,renderer_canvas=renderer_canvas)
(out/'report.json').write_text(json.dumps(report,indent=2),encoding='utf8')
print(json.dumps(report),flush=True)
for name in ('plain','p3'):
    old=np.array(report['stock'][name]['inside']);new=np.array(report['native'][name]['inside'])
    assert np.max(abs(old-new))<=2,(name,old,new)
    assert report['stock'][name]['canvas']==report['native'][name]['canvas']
assert report['native']['plain']['canvas']==report['native']['p3']['canvas']
assert all(max(abs(c-32) for c in report['native'][name]['renderer_canvas'])<=1
           for name in ('plain','p3')),report
assert report['native']['plain']['inside']!=report['native']['p3']['inside'],'ICC transform disappeared'
(out/'report.json').write_text(json.dumps(report,indent=2),encoding='utf8')
print('PASS WGC SDR canvas and preserved source ICC:',json.dumps(report),flush=True)
