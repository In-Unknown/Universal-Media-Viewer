"""Actual Shell and worker regression: browsing private images must not spawn caches."""
import ctypes,json,os,subprocess,sys,time,winreg
from pathlib import Path
from PIL import Image
sys.stdout.reconfigure(encoding='utf-8')
ROOT=Path(__file__).resolve().parents[2]
OUT=ROOT/'task-records/2026-11-18-portable-storage/verification'
CACHE=ROOT/'portable_config/cache'

def files():
    return {str(p.relative_to(CACHE)) for p in CACHE.rglob('*') if p.is_file()}

def main():
    OUT.mkdir(parents=True,exist_ok=True)
    fixtures=CACHE/'self-exclusion-test';fixtures.mkdir(exist_ok=True)
    image=Image.new('RGB',(80,80),'#68b4a2')
    png=fixtures/'cover.png';ico=fixtures/'cover.ico'
    image.save(png);image.convert('RGBA').save(ico,bitmap_format='bmp')
    probe=ROOT/'portable_config/tests/shell-media-probe.exe'
    alias=OUT/'cache-alias'
    os.symlink(fixtures,alias,target_is_directory=True)
    try:
        before=files();results=[]
        for index,(path,mode) in enumerate([(png,'icon-only'),(ico,'icon-only'),(ico,'direct-thumbnail'),(alias/'cover.png','icon-only'),(alias/'cover.ico','direct-thumbnail')]*2):
            result=subprocess.run([str(probe),str(path),str(OUT/('probe-'+str(index))),mode],capture_output=True,timeout=12,creationflags=subprocess.CREATE_NO_WINDOW)
            assert result.returncode==0,result.stdout.decode(errors='replace')
            results.append({'path':str(path),'mode':mode,'ok':True})
        for path in (png,ico,alias/'cover.png'):
            result=subprocess.run([str(ROOT/'portable_config/windows/cover-worker.exe'),'--ensure',str(path)],capture_output=True,timeout=3,creationflags=subprocess.CREATE_NO_WINDOW)
            assert result.returncode==50,result.returncode
        time.sleep(.6)
        assert files()==before,sorted(files()-before)
        # An ordinary image outside the cache still gets a normal cover.
        normal=OUT/'ordinary.png';image.save(normal)
        result=subprocess.run([str(ROOT/'portable_config/windows/cover-worker.exe'),'--ensure',str(normal)],capture_output=True,timeout=15,creationflags=subprocess.CREATE_NO_WINDOW)
        assert result.returncode==0,result.stdout
        query=ctypes.WinDLL('shlwapi').AssocQueryStringW
        query.argtypes=[ctypes.c_uint,ctypes.c_uint,ctypes.c_wchar_p,ctypes.c_wchar_p,ctypes.c_wchar_p,ctypes.POINTER(ctypes.c_uint)]
        formats=json.loads((ROOT/'portable_config/windows/media-formats.json').read_text())
        effective=[]
        for group in formats.values():
            for ext in group:
                value=ctypes.create_unicode_buffer(32768);size=ctypes.c_uint(len(value))
                assert query(0,2,'.'+ext,'open',value,ctypes.byref(size))==0,ext
                assert value.value.casefold()==str(ROOT/'build/runtime/mpv.exe').casefold(),(ext,value.value)
                effective.append(ext)
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER,r'Software\Microsoft\Windows\CurrentVersion\Run') as key:
            try:winreg.QueryValueEx(key,'mpv Viewer Associations')
            except FileNotFoundError:pass
            else:raise AssertionError('Legacy automatic startup still registered')
        repair=json.loads((CACHE/'associations/repair-report.json').read_text(encoding='utf-8-sig'))
        assert repair['ok']
        report={'passed':True,'cache_files_unchanged_during_internal_probes':True,'aliases_checked':True,'normal_cover_generation':True,'formats':len(effective),'startup_removed':True,'probes':results}
        (OUT/'portable-storage-report.json').write_text(json.dumps(report,ensure_ascii=False,indent=2),encoding='utf-8')
        print(json.dumps({k:v for k,v in report.items() if k!='probes'}))
    finally:
        alias.unlink(missing_ok=True)
        png.unlink(missing_ok=True);ico.unlink(missing_ok=True);fixtures.rmdir()
if __name__=='__main__':main()
