"""Exercise the native media-source client through the existing cover worker."""
import argparse, hashlib, json, subprocess, time, winreg, shutil, os
from pathlib import Path
from PIL import Image, ImageChops, ImageStat
ROOT=Path(__file__).resolve().parents[2]

def main():
    ap=argparse.ArgumentParser();ap.add_argument('--sample',type=Path,required=True);ap.add_argument('--out',type=Path,required=True);a=ap.parse_args()
    out=a.out.resolve();out.mkdir(parents=True,exist_ok=True);before=hashlib.sha256(a.sample.read_bytes()).hexdigest()
    # A fresh identity bypasses old cover caches, exercising today's native client.
    rows=[]
    for name,path in [('ncm',a.sample),('mp3',out/'reference.mp3'),('flac-ncm',out/'fixture-flac.ncm')]:
        original=path;path=out/('native-client-'+name+path.suffix)
        shutil.copyfile(original,path);os.utime(path,None)
        start=time.perf_counter()
        r=subprocess.run([str(ROOT/'portable_config/windows/cover-worker.exe'),'--icon',str(path)],capture_output=True,timeout=30,creationflags=subprocess.CREATE_NO_WINDOW)
        assert r.returncode==0,(name,r.stderr.decode(errors='replace'))
        icon=Path(r.stdout.decode('utf-8'));assert icon.is_file()
        with Image.open(icon) as im:
            assert min(im.size)>=32
            assert max(ImageStat.Stat(im.convert('RGB')).stddev)>10,'Blank icon'
        png=icon.with_suffix('.png');assert png.exists()
        kind=icon.with_suffix('.kind').read_text(encoding='utf-16le');assert kind=='audio',kind
        rows.append({'name':name,'ms':round((time.perf_counter()-start)*1000,2),'icon':str(icon),'png':str(png),'kind':kind})
    with Image.open(rows[0]['png']) as first,Image.open(rows[1]['png']) as second:
        difference=ImageStat.Stat(ImageChops.difference(first.convert('RGB'),second.convert('RGB').resize(first.size))).mean
        # The existing native MP3 thumbnail path and FFmpeg resample JPEG edges
        # differently; allow three 8-bit levels, not a different cover image.
        assert max(difference)<3,difference
    try:
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER,r'Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\.ncm\UserChoice') as key:choice=winreg.QueryValueEx(key,'ProgId')[0]
    except FileNotFoundError:choice=None
    assert hashlib.sha256(a.sample.read_bytes()).hexdigest()==before
    report={'passed':True,'covers':rows,'cover_mean_pixel_difference':difference,'source_unchanged':True,'user_choice':choice}
    (out/'shell-report.json').write_text(json.dumps(report,ensure_ascii=False,indent=2),encoding='utf-8')
    print(json.dumps(report,ensure_ascii=False))
if __name__=='__main__':main()
