"""Compare old lock scope with production concurrent byte-cache reads."""
import json,subprocess
from player_session import ROOT
out=ROOT/'portable_config/cache/runtime/audio-cache-contention';out.mkdir(parents=True,exist_ok=True)
windows=ROOT/'portable_config/windows'
code=(windows/'media-source.cpp').read_text(encoding='utf8')
start=code.index('class BufferedSource')
end=code.index('struct Cached',start)
section=code[start:end]
assert section.count('guard.unlock();')==section.count('guard.lock();')==1
legacy=out/'legacy-source.cpp'
legacy.write_text(code[:start]+section.replace('guard.unlock();','').replace('guard.lock();','')+code[end:],encoding='utf8')
reports={}
for mode in ('before','after'):
    exe=out/(mode+'.exe')
    command=['C:/msys64/mingw64/bin/g++.exe','-std=c++17','-O2','-static','-pthread','-I'+str(windows),
        '-o',str(exe),str(ROOT/'portable_config/tests/media-cache-contention.cpp'),
        str(windows/'ncmdump/aes.cpp'),str(windows/'third-party/cjson/cJSON.cpp'),'-lws2_32','-lbcrypt','-lz']
    if mode=='before':command.insert(1,'-DVIEWER_MEDIA_SOURCE_CPP="'+legacy.as_posix()+'"')
    subprocess.run(command,check=True)
    reports[mode]=json.loads(subprocess.check_output([str(exe)]+(['legacy'] if mode=='before' else [])))
    assert reports[mode]['stats']['bytes']==3*256*1024
    assert reports[mode]['stats']['total_bytes']==4*256*1024
(out/'report.json').write_text(json.dumps(reports,indent=2),encoding='utf8')
print(json.dumps(reports))
