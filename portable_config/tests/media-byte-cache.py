"""Exercise production byte LRU: range exactness, hits, cap and invalidation."""
import json,os,subprocess,time,urllib.request
from pathlib import Path
from player_session import ROOT
out=ROOT/'portable_config/cache/runtime/media-byte-cache';out.mkdir(parents=True,exist_ok=True)
ready=out/'ready.json';ready.unlink(missing_ok=True)
proc=subprocess.Popen([str(ROOT/'portable_config/windows/media-source.exe'),'--serve',str(os.getpid()),str(ready)],creationflags=subprocess.CREATE_NO_WINDOW)
http=urllib.request.build_opener(urllib.request.ProxyHandler({}))
try:
    for _ in range(100):
        if ready.exists():break
        time.sleep(.025)
    base=json.loads(ready.read_text())['base']
    paths=[];maximum=0
    for i in range(4):
        path=out/f'{i}.bin';paths.append(path)
        with path.open('wb') as f:f.write(bytes([i+1])*64);f.truncate(56*1024**2)
        url=base+str(path).encode().hex()
        # Several independent 8 MiB requests force per-source and global eviction.
        for j in range(7):
            request=urllib.request.Request(url+'/media',headers={'Range':f'bytes={j*8*1024**2}-{(j+1)*8*1024**2-1}'})
            data=http.open(request,timeout=10).read()
            assert len(data)==8*1024**2
            assert data[:64]==(bytes([i+1])*64 if j==0 else bytes(64))
            assert not any(data[64:])
            stat=json.loads(http.open(url+'/cache-stats').read())
            assert stat['bytes']<=48*1024**2 and stat['total_bytes']<=144*1024**2,stat
            maximum=max(maximum,stat['total_bytes'])
        before=stat['hits']
        request=urllib.request.Request(url+'/media',headers={'Range':'bytes=50000000-50000063'})
        assert http.open(request).read()==bytes(64)
        stat=json.loads(http.open(url+'/cache-stats').read());assert stat['hits']>before
    changed=out/'replacement.bin';changed.write_bytes(b'changed source bytes')
    changed.replace(paths[-1])
    assert http.open(url+'/media').read()==b'changed source bytes'
    report={'max_cached_mib':maximum/1024**2,'range_bytes_exact':True,'revisit_hits':True,'replacement_invalidates':True}
    (out/'report.json').write_text(json.dumps(report,indent=2));print(report)
finally:
    proc.terminate();proc.wait(timeout=5)
    for path in out.glob('*.bin'):path.unlink(missing_ok=True)
