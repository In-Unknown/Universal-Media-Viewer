"""Independent NCM reference, random-access and standard decoder integration checks."""
import argparse, concurrent.futures, hashlib, json, os, struct, subprocess, time
import urllib.request, urllib.error
from pathlib import Path
from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes
from cryptography.hazmat.primitives import padding

ROOT=Path(__file__).resolve().parents[2]
CORE=b'hzHRAmso5kInbaxW'
META=bytes.fromhex('2331346c6a6b5f215c5d2630553c2728')
U32=lambda n:struct.pack('<I',n)
HTTP=urllib.request.build_opener(urllib.request.ProxyHandler({}))

def aes(data,key,encrypt=False):
    cipher=Cipher(algorithms.AES(key),modes.ECB())
    if encrypt:
        p=padding.PKCS7(128).padder();data=p.update(data)+p.finalize()
        enc=cipher.encryptor();return enc.update(data)+enc.finalize()
    dec=cipher.decryptor();data=dec.update(data)+dec.finalize()
    p=padding.PKCS7(128).unpadder();return p.update(data)+p.finalize()

def mask(key):
    box=list(range(256));last=0
    for i in range(256):
        c=(box[i]+last+key[i%len(key)])&255
        box[i],box[c]=box[c],box[i];last=c
    return bytes(box[(box[(i+1)&255]+box[(box[(i+1)&255]+((i+1)&255))&255])&255] for i in range(256))

def xor(data,table):
    # Independent byte-oriented reference, not the C++ adapter.
    return bytes(b^table[i%len(table)] for i,b in enumerate(data))

def unpack(path):
    data=path.read_bytes();assert data[:8]==b'CTENFDAM';pos=10
    def block():
        nonlocal pos
        n=struct.unpack_from('<I',data,pos)[0];pos+=4
        b=data[pos:pos+n];pos+=n;return b
    key=aes(xor(block(),b'\x64'),CORE)[17:]
    import base64
    meta=json.loads(aes(base64.b64decode(xor(block(),b'\x63')[22:]),META)[6:])
    pos+=5;frame,n=struct.unpack_from('<II',data,pos);pos+=8
    cover=data[pos:pos+n];pos+=frame
    return xor(data[pos:],mask(key)),meta,cover

def pack(path,payload,metadata,cover=b''):
    import base64
    key=b'media-source-independent-fixture-key'
    encrypted=xor(aes(b'neteasecloudmusic'+key,CORE,True),b'\x64')
    meta=xor(b"163 key(Don't modify):"+base64.b64encode(aes(b'music:'+json.dumps(metadata,ensure_ascii=False).encode(),META,True)),b'\x63')
    # Prefix is exactly 22 bytes in the format (includes its trailing colon).
    assert len(b"163 key(Don't modify):")==22
    path.write_bytes(b'CTENFDAM\0\0'+U32(len(encrypted))+encrypted+U32(len(meta))+meta+b'\0'*5+U32(len(cover))+U32(len(cover))+cover+xor(payload,mask(key)))

def run(*args):
    return subprocess.check_output(list(map(str,args)),stderr=subprocess.PIPE,creationflags=subprocess.CREATE_NO_WINDOW,timeout=30)

def probe(path):
    return json.loads(run('ffprobe','-v','error','-show_format','-show_streams','-of','json',path))

def pcm(path,seek=0,duration=1):
    return hashlib.sha256(run('ffmpeg','-v','error','-nostdin','-ss',seek,'-i',path,'-t',duration,'-map','0:a:0','-f','s16le','-')).hexdigest()

def main():
    p=argparse.ArgumentParser();p.add_argument('--sample',type=Path,required=True);p.add_argument('--out',type=Path,required=True);args=p.parse_args()
    out=args.out.resolve();out.mkdir(parents=True,exist_ok=True)
    before=hashlib.sha256(args.sample.read_bytes()).hexdigest();original,metadata,cover=unpack(args.sample)
    ready=out/'service.json';ready.unlink(missing_ok=True)
    proc=subprocess.Popen([str(ROOT/'portable_config/windows/media-source.exe'),'--serve',str(os.getpid()),str(ready)],stdout=subprocess.PIPE,stderr=subprocess.PIPE,creationflags=subprocess.CREATE_NO_WINDOW)
    try:
        start=time.perf_counter()
        while not ready.exists():
            assert proc.poll() is None,proc.communicate()[1].decode()
            assert time.perf_counter()-start<5
            time.sleep(.01)
        service=json.loads(ready.read_text());ready.unlink();report={'startup_ms':round((time.perf_counter()-start)*1000,2)}
        def url(path):return service['base']+str(path.resolve()).encode().hex()+'/audio'
        def get(u,start=None,end=None,method='GET',range_value=None):
            headers={}
            if start is not None:headers['Range']=f'bytes={start}-{end if end is not None else ""}'
            if range_value:headers['Range']=range_value
            with HTTP.open(urllib.request.Request(u,headers=headers,method=method),timeout=10) as response:return response.status,dict(response.headers),response.read()
        u=url(args.sample);start=time.perf_counter();status,headers,virtual=get(u);report['full_read_ms']=round((time.perf_counter()-start)*1000,2)
        assert status==200
        prefix=len(virtual)-len(original);assert virtual[prefix:]==original
        baseline=out/'reference.mp3';baseline.write_bytes(virtual)
        assert get(u,method='HEAD')[1]['Content-Length']==str(len(virtual))
        ranges=[(0,0),(0,9),(prefix-5,prefix+12),(prefix+253,prefix+1027),(len(virtual)-257,len(virtual)-1),(712345,745678)]
        def check(r):
            status,h,data=get(u,*r);assert status==206 and data==virtual[r[0]:r[1]+1];return len(data)
        with concurrent.futures.ThreadPoolExecutor(max_workers=6) as pool:report['ranges']=list(pool.map(check,ranges*3))
        assert get(u,range_value='bytes=-127')[2]==virtual[-127:]
        try:get(u,len(virtual))
        except urllib.error.HTTPError as e:assert e.code==416
        else:raise AssertionError('Out of bounds range accepted')
        start=time.perf_counter();info=probe(u);report['probe_ms']=round((time.perf_counter()-start)*1000,2)
        tags=info['format']['tags'];assert tags['title']==metadata['musicName'] and tags['album']==metadata['album']
        assert any(s.get('disposition',{}).get('attached_pic') for s in info['streams'])
        assert abs(float(info['format']['duration'])-metadata['duration']/1000)<.2
        report['sample']={'tags':tags,'streams':info['streams'],'virtual_bytes':len(virtual),'metadata_bytes':prefix}
        for seek in (0,123,350):assert pcm(u,seek)==pcm(baseline,seek),f'Seek PCM mismatch at {seek}'
        for fmt in ('mp3','flac'):
            raw=out/f'fixture.{fmt}'
            run('ffmpeg','-v','error','-y','-f','lavfi','-i','sine=frequency=1000:duration=3','-metadata','title=Original title','-metadata','comment=Preserve this field','-metadata','lyrics=[00:00.00]Embedded lyric',raw)
            fixture=out/f'fixture-{fmt}.ncm';pack(fixture,raw.read_bytes(),{'musicName':'加载器测试','artist':[['测试艺术家',1]],'album':'测试专辑','format':fmt},cover)
            f_url=url(fixture);finfo=probe(f_url);ftags={k.lower():v for k,v in finfo['format']['tags'].items()}
            assert ftags['title']=='加载器测试',ftags
            assert ftags['comment']=='Preserve this field',ftags
            assert any('lyric' in k for k in ftags),ftags
            assert any(s.get('disposition',{}).get('attached_pic') for s in finfo['streams'])
            assert pcm(f_url,.75)==pcm(raw,.75),fmt
            report[fmt]={'tags':ftags,'seek_pcm_equal':True}
        for name,data in [('short',b'CTENFDAM'),('oversize',b'CTENFDAM\0\0'+U32(0xffffffff)),('broken-cover',args.sample.read_bytes()[:2000])]:
            bad=out/(name+'.ncm');bad.write_bytes(data)
            try:get(url(bad))
            except urllib.error.HTTPError as e:assert e.code==422
            else:raise AssertionError('Malformed NCM accepted: '+name)
            bad.unlink()
        assert probe(u)['format']['tags']['title']==metadata['musicName']
        assert hashlib.sha256(args.sample.read_bytes()).hexdigest()==before
        report['source_sha256']=before;report['passed']=True
        (out/'source-report.json').write_text(json.dumps(report,ensure_ascii=False,indent=2),encoding='utf-8')
        print(json.dumps({'passed':True,'startup_ms':report['startup_ms'],'probe_ms':report['probe_ms'],'formats':['mp3','flac'],'random_access':True,'source_unchanged':True},ensure_ascii=False))
    finally:
        proc.terminate();proc.wait(timeout=5);ready.unlink(missing_ok=True)

if __name__=='__main__':main()
