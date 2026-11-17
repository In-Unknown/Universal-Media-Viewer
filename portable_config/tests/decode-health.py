"""Corrupt actual MPEG2 packet payloads; inspect native AVFrame flags and PTS."""
from pathlib import Path
import subprocess,json
ROOT=Path(__file__).resolve().parents[2]
OUT=ROOT/'portable_config/cache/decode-health-test';OUT.mkdir(parents=True,exist_ok=True)
source=OUT/'healthy.ts'
subprocess.run(['ffmpeg','-v','error','-y','-f','lavfi','-i','testsrc2=size=320x240:rate=25:duration=4','-c:v','mpeg2video','-g','12','-f','mpegts',str(source)],check=True,timeout=20)
data=bytearray(source.read_bytes());packets=len(data)//188
for n in range(packets//3,2*packets//3,11):
 at=n*188
 if (data[at+3]>>4)&1:
  for i in range(70,170):data[at+i]^=0xA5
broken=OUT/'damaged.ts';broken.write_bytes(data)
report={}
for file in (source,broken):
 output=OUT/(file.stem+'.jsonl')
 subprocess.run([str(ROOT/'portable_config/windows/decode-scan-v3.exe'),str(file),str(output)],check=True,timeout=30)
 records=[json.loads(line) for line in output.read_text().splitlines()]
 summary=records[-1];events=[r for r in records if r.get('severity',0)>0]
 assert summary['type']=='complete'
 if file==source:assert summary['frames']==100 and not events
 else:
  assert events,'Corruption was not detected'
  assert any(r.get('flags',0) for r in events),'Missing structured frame/packet flags'
  assert all(-.1<=e['pts']<4.1 for e in events),'Error overlay is not on media-relative time'
 report[file.name]={'summary':summary,'events':len(events),'sample':events[:3]}
(OUT/'report.json').write_text(json.dumps(report,indent=2))
print(json.dumps(report,indent=2))
