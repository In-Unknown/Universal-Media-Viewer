"""Actual Shell thumbnails/icons and shared taskbar identity for NCM and MP3."""
import argparse
import ctypes as c, json, subprocess, time, uuid
from ctypes import wintypes as wt
from pathlib import Path
from PIL import Image,ImageStat
from player_session import Player,ROOT
from window_capture import window
OUT=ROOT/'task-records/2026-11-17-ncm-playback/verification'
shell,ole=c.OleDLL('shell32'),c.OleDLL('ole32')
class GUID(c.Structure):_fields_=[('data',c.c_ubyte*16)]
def guid(text):return GUID((c.c_ubyte*16).from_buffer_copy(uuid.UUID(text).bytes_le))
class KEY(c.Structure):_fields_=[('fmtid',GUID),('pid',wt.DWORD)]
FMT=guid('9f4c2855-9f79-4b39-a8d0-e1d42de1d5f3');IID=guid('886d8eeb-8cf2-4446-8d02-cdba1dbdcf99')
shell.SHGetPropertyStoreForWindow.argtypes=[wt.HWND,c.POINTER(GUID),c.POINTER(c.c_void_p)]
ole.PropVariantClear.argtypes=[c.c_void_p]
def properties(w):
    obj=c.c_void_p();assert shell.SHGetPropertyStoreForWindow(w,c.byref(IID),c.byref(obj))==0
    table=c.cast(obj,c.POINTER(c.POINTER(c.c_void_p))).contents
    get=c.WINFUNCTYPE(c.c_long,c.c_void_p,c.POINTER(KEY),c.c_void_p)(table[5]);result={}
    try:
        for name,pid in [('app_id',5),('icon',3),('command',2),('name',4)]:
            v=c.create_string_buffer(24);assert get(obj,c.byref(KEY(FMT,pid)),v)==0
            result[name]=c.wstring_at(c.c_void_p.from_buffer(v,8).value) if c.c_ushort.from_buffer(v).value==31 else None
            ole.PropVariantClear(v)
    finally:c.WINFUNCTYPE(c.c_ulong,c.c_void_p)(table[2])(obj)
    return result

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('sample', type=Path, help='NCM audio sample with embedded cover art')
    parser.add_argument('reference_mp3', type=Path, help='MP3 reference with embedded cover art')
    args = parser.parse_args()
    if not args.sample.is_file():
        parser.error('sample must be an existing file')
    if not args.reference_mp3.is_file():
        parser.error('reference_mp3 must be an existing file')
    OUT.mkdir(parents=True, exist_ok=True)
    ole.CoInitialize(None);report={}
    probe=ROOT/'portable_config/tests/shell-media-probe.exe'
    for mode in ('icon-only','thumbnail-only'):
        prefix=OUT/('ncm-'+mode)
        r=subprocess.run([str(probe),str(args.sample.resolve()),str(prefix),mode],capture_output=True,timeout=15,creationflags=subprocess.CREATE_NO_WINDOW)
        assert r.returncode==0,r.stdout.decode(errors='replace')
        report[mode]=r.stdout.decode(errors='replace')
    for suffix in ('icon-only-icon.bmp','thumbnail-only-thumbnail.bmp'):
        with Image.open(OUT/('ncm-'+suffix)) as im:assert max(ImageStat.Stat(im.convert('RGB')).stddev)>10
    with Player(OUT/'group-ncm') as a,Player(OUT/'group-mp3') as b:
        for p,path in ((a,args.sample.resolve()),(b,args.reference_mp3.resolve())):
            p.cmd('set_property','mute',True);p.cmd('loadfile',str(path))
            p.wait(lambda:(p.prop('user-data/viewer/taskbar-thumbnail') or {}).get('source')=='cover',12)
        def same_group():
            aa,bb=properties(window(a.proc.pid)),properties(window(b.proc.pid))
            return (aa,bb) if aa['app_id']==bb['app_id'] and aa['app_id'].startswith('mpv.Viewer.Audio') else None
        pair=a.wait(same_group,8)
        report['taskbar_properties']=pair
        report['taskbar_states']=[p.prop('user-data/viewer/taskbar-thumbnail') for p in (a,b)]
        for item in report['taskbar_states']:
            assert item['kind']=='audio' and item['family_id']=='mpv.Viewer.Audio'
            assert item['source']=='cover'
    report['passed']=True
    (OUT/'shell-integration-report.json').write_text(json.dumps(report,ensure_ascii=False,indent=2),encoding='utf-8')
    print(json.dumps(report,ensure_ascii=False))
if __name__=='__main__':main()
