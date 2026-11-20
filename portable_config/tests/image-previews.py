"""Real window startup + installed taskbar HICON + Windows Shell pixels.

Run against the original large EXR. Cache files may be moved aside separately
to measure a cold application cache; this test never modifies the source.
"""
import argparse, ctypes as c, json, struct, subprocess, time
from ctypes import wintypes as wt
from pathlib import Path
import numpy as np
from PIL import Image
from player_session import Player, ROOT
from window_capture import capture_client, window, u, g

parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--source',type=Path,required=True)
parser.add_argument('--output',type=Path,required=True)
args=parser.parse_args();out=args.output.resolve();out.mkdir(parents=True,exist_ok=True)
source=args.source.resolve();worker=ROOT/'portable_config/windows/cover-worker.exe'

def installed_icon(hwnd,size):
    u.SendMessageW.argtypes=[wt.HWND,wt.UINT,wt.WPARAM,wt.LPARAM];u.SendMessageW.restype=c.c_ssize_t
    u.DrawIconEx.argtypes=[wt.HDC,c.c_int,c.c_int,wt.HICON,c.c_int,c.c_int,wt.UINT,wt.HBRUSH,wt.UINT]
    g.CreateDIBSection.argtypes=[wt.HDC,c.c_void_p,wt.UINT,c.POINTER(c.c_void_p),wt.HANDLE,wt.DWORD]
    g.CreateDIBSection.restype=wt.HBITMAP
    icon=u.SendMessageW(hwnd,0x7f,1,0);assert icon
    dc=g.CreateCompatibleDC(None);bits=c.c_void_p()
    header=struct.pack('<IiiHHIIiiII',40,size,-size,1,32,0,size*size*4,0,0,0,0)
    bitmap=g.CreateDIBSection(dc,header,0,c.byref(bits),None,0);assert bitmap
    old=g.SelectObject(dc,bitmap)
    try:
        c.memset(bits,255,size*size*4)
        assert u.DrawIconEx(dc,0,0,icon,size,size,0,None,3)
        return Image.frombytes('RGB',(size,size),c.string_at(bits,size*size*4),'raw','BGRX')
    finally:
        g.SelectObject(dc,old);g.DeleteObject(bitmap);g.DeleteDC(dc)

started=time.perf_counter();report={};states=[]
with Player(out/'player',isolate_input=True,extra_args=[str(source)]) as p:
    first=None;deadline=time.perf_counter()+60;last_phase=None
    while time.perf_counter()<deadline:
        status=p.prop('user-data/viewer/image-stream-status') or {}
        assert status.get('phase')!='error',status
        phase=status.get('phase')
        icon_state=p.prop('user-data/viewer/taskbar-thumbnail') or {}
        if icon_state.get('source')=='cover' and 'taskbar_ms' not in report:
            report['taskbar_ms']=(time.perf_counter()-started)*1000
        if phase!=last_phase:states.append({'ms':(time.perf_counter()-started)*1000,**status});last_phase=phase
        hwnd=window(p.proc.pid)
        if hwnd and u.IsWindowVisible(hwnd):
            shot=capture_client(hwnd);a=np.asarray(shot)
            # The middle half is image for the star map. Ignore chrome/toasts.
            patch=a[a.shape[0]//4:a.shape[0]*3//4,a.shape[1]//4:a.shape[1]*3//4,:3]
            gray=np.max(patch,axis=2)-np.min(patch,axis=2)<=1
            loading=gray & (np.min(patch,axis=2)>=30) & (np.max(patch,axis=2)<=51)
            if first is None and np.mean(loading)<.1 and np.std(patch)>1:
                first=(time.perf_counter()-started)*1000
                report['first_pixels_ms']=first;report['first_pixels_phase']=phase
                shot.save(out/'first-window.png')
        if phase=='viewport':
            assert first is not None,'No actual image pixels'
            report['viewport_ms']=(time.perf_counter()-started)*1000
            report['decode_ms']=status.get('decode_ms');break
        time.sleep(.025)
    else:raise AssertionError('No complete image')
    assert report['first_pixels_ms']<report['viewport_ms']-500,report
    p.wait(lambda:(p.prop('user-data/viewer/taskbar-thumbnail') or {}).get('source')=='cover',20)
    thumbnail=p.prop('user-data/viewer/taskbar-thumbnail');report['taskbar']=thumbnail
    assert Path(thumbnail['path'])==source,thumbnail
    size=thumbnail['large_size'];icon=installed_icon(hwnd,size);icon.save(out/'taskbar.png')
    ico=Path(subprocess.check_output([str(worker),'--icon',str(source)],timeout=30).decode())
    expected=Image.new('RGBA',(size,size),'white');expected.alpha_composite(Image.open(ico).ico.getimage((size,size)).convert('RGBA'))
    error=np.abs(np.asarray(icon).astype(float)-np.asarray(expected.convert('RGB')).astype(float))
    report['taskbar_pixel_mean_error']=float(error.mean());assert error.mean()<1,report
    # The stock loading gray is never accepted as the content icon.
    assert np.std(np.asarray(icon))>5
    capture_client(hwnd).save(out/'final-window.png')
report['states']=states
probe=out/'shell-probe.exe'
subprocess.run(['C:/msys64/mingw64/bin/g++.exe','-std=c++17','-municode','-O2','-static',
    str(ROOT/'portable_config/tests/shell-media-probe.cpp'),'-o',str(probe),
    '-lole32','-luuid','-lshlwapi','-lshell32','-ladvapi32','-lgdi32'],check=True,capture_output=True)
result=subprocess.run([str(probe),str(source),str(out/'shell')],capture_output=True,check=True,timeout=15)
(out/'shell.txt').write_bytes(result.stdout)
assert b'thumbnail=0x00000000' in result.stdout,result.stdout
shell=Image.open(out/'shell-icon.bmp').convert('RGB')
expected=Image.new('RGBA',(32,32),'white');expected.alpha_composite(Image.open(ico).ico.getimage((16,16)).convert('RGBA'),(8,8))
error=np.abs(np.asarray(shell).astype(float)-np.asarray(expected.convert('RGB')).astype(float))
report['shell_icon_pixel_mean_error']=float(error.mean());assert error.mean()<1,report
thumb=np.asarray(Image.open(out/'shell-thumbnail.bmp').convert('RGB'))
report['shell_thumbnail_std']=float(np.std(thumb));assert np.std(thumb)>1
(out/'report.json').write_text(json.dumps(report,indent=2),encoding='utf-8')
print(json.dumps(report,indent=2),flush=True)
