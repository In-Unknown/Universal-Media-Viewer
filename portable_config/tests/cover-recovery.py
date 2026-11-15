"""Exercise cold/warm icons, invalidation, video fallback and negative caching."""
import json,os,re,shutil,subprocess,time
from pathlib import Path
from PIL import Image
ROOT=Path(__file__).resolve().parents[2]
OUT=ROOT/'portable_config/cache/cover-recovery';OUT.mkdir(parents=True,exist_ok=True)
WORKER=ROOT/'portable_config/windows/cover-worker.exe'
PROBE=ROOT/'portable_config/tests/shell-media-probe.exe'
CACHE=Path(os.environ['LOCALAPPDATA'])/'mpv-viewer/covers-v2'
ffmpeg=shutil.which('ffmpeg');tag=str(time.time_ns())
report={}
def probe(path,label):
    p=subprocess.run([str(PROBE),str(path),str(OUT/label),'icon-only'],capture_output=True,timeout=10)
    text=p.stdout.decode(errors='replace');assert p.returncode==0,text
    match=re.search(r'mpv-cover:([0-9a-f]{64}):(ready|pending)',text);assert match,text
    return match[1],match[2],float(re.search(r'icon-location-ms=([\d.]+)',text)[1])
image=OUT/('cold-'+tag+'.png');Image.new('RGB',(320,200),'#4bc89f').save(image)
key,state,ms=probe(image,'cold');report['cold']={'state':state,'callback_ms':ms};assert state=='pending'
for _ in range(100):
    if (CACHE/(key+'.ico')).exists():break
    time.sleep(.05)
assert (CACHE/(key+'.ico')).exists(),'Background icon generation did not finish'
_,state,ms=probe(image,'warm');report['warm']={'state':state,'callback_ms':ms};assert state=='ready'
Image.new('RGB',(321,200),'#dc7f22').save(image)
newkey,state,ms=probe(image,'modified');assert newkey!=key and state=='pending';report['invalidated']=True
def make(name,inputs,tail):
    p=OUT/(name+'-'+tag+'.mp4')
    subprocess.run([ffmpeg,'-v','error','-nostdin','-y',*inputs,*tail,str(p)],check=True,timeout=30)
    return p
lead=make('black-lead',['-f','lavfi','-i','color=black:size=320x200:rate=12:duration=10','-f','lavfi','-i','testsrc2=size=320x200:rate=12:duration=2'],['-filter_complex','[0:v][1:v]concat=n=2:v=1:a=0','-c:v','libx264','-preset','ultrafast'])
black=make('all-black',['-f','lavfi','-i','color=black:size=320x200:rate=12:duration=1'],['-c:v','libx264','-preset','ultrafast'])
# Transport streams tolerate missing tail/index data; this is a real truncated
# file, not a renamed valid fixture. Preserve enough packets to decode frames.
ts=OUT/('truncated-'+tag+'.ts')
subprocess.run([ffmpeg,'-v','error','-nostdin','-y','-f','lavfi','-i','testsrc2=size=320x200:rate=12:duration=3','-c:v','mpeg2video','-f','mpegts',str(ts)],check=True,timeout=20)
data=ts.read_bytes();ts.write_bytes(data[:int(len(data)*.61)])
for path in (lead,black,ts):
    start=time.perf_counter()
    r=subprocess.run([str(WORKER),'--fallback',str(path)],capture_output=True,timeout=35)
    assert r.returncode==0,(path,r.stdout,r.stderr)
    key,state,_=probe(path,path.stem);assert state=='ready'
    method=(CACHE/(key+'.info')).read_text(encoding='utf-16le')
    im=Image.open(CACHE/(key+'.png')).convert('RGB')
    if path==lead:
        from PIL import ImageStat
        assert max(ImageStat.Stat(im).stddev)>20,'Black opening frame was not replaced'
    report[path.stem.split('-'+tag)[0]]={'elapsed_ms':round((time.perf_counter()-start)*1000,1),'method':method}
bad=OUT/('broken-'+tag+'.avi');bad.write_bytes(b'not a decodable media file\x00'*300)
start=time.perf_counter();r=subprocess.run([str(WORKER),'--ensure',str(bad)],timeout=35);assert r.returncode!=0
first=time.perf_counter()-start
start=time.perf_counter();r=subprocess.run([str(WORKER),'--ensure',str(bad)],timeout=5);second=time.perf_counter()-start
assert r.returncode!=0 and second<.5
report['unrecoverable']={'first_ms':first*1000,'negative_cache_ms':second*1000}
(OUT/'report.json').write_text(json.dumps(report,indent=2),encoding='utf-8');print(json.dumps(report,indent=2),flush=True)
