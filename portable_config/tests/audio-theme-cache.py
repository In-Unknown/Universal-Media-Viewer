"""Synthetic background pixel/cache regression; no user media is read."""
import hashlib
import json
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
runtime = ROOT/'portable_config/cache/runtime'
runtime.mkdir(parents=True, exist_ok=True)


def lua(value):
    return '"'+''.join('\\%03d'%b for b in str(value).encode('utf8'))+'"'


with tempfile.TemporaryDirectory(prefix='theme-regression-', dir=runtime) as directory:
    folder = Path(directory)
    fixture = folder/'fixture.bin'; fixture.write_bytes(b'viewer-theme-regression\0'*128)
    paths = folder/'paths.lua'
    paths.write_text('return {cache='+lua(folder)+',file=function(name) return '+lua(str(folder)+'/')+'..name end}', encoding='utf8')
    script = folder/'test.lua'
    script.write_text('''
local original=mp.find_config_file
mp.find_config_file=function(name)
    if name=='script-modules/viewer-paths.lua' then return PATHS end
    return original(name)
end
local theme=assert(loadfile(original('script-modules/viewer-audio-theme.lua')))()
local utils=require 'mp.utils'
local input=FIXTURE;local folder=FOLDER;local image
mp.command_native_async=function(args,done) image=args[2];done(true,{});return 1 end
mp.abort_async_command=function() end
local function bytes(file) local f=assert(io.open(file,'rb'));local data=f:read('*a');f:close();return data end
local function prepare() theme.prepare(input,function() end);return bytes(image) end
local ok,err=pcall(function()
    local cold=prepare();local grid=theme.luminance
    local warm=prepare()
    assert(cold==warm,'cached pixels changed')
    for i=0,191 do assert(grid[i]==theme.luminance[i],'cached contrast grid changed') end
    assert(#cold==54+2112*1504*4,'wrong raster size')
    local output=assert(io.open(folder..'/result-'..mp.get_property_number('pid')..'.bmp','wb'));output:write(cold);output:close()
    if DEEP then
        local cached=image;local f=assert(io.open(cached,'wb'));f:write('broken');f:close()
        assert(prepare()==cold,'corrupt cache did not regenerate exact pixels')
        -- Distinct file contents produce independently keyed immutable themes.
        for i=1,6 do
            local f=assert(io.open(input,'wb'));f:write(string.rep(tostring(i),128+i));f:close()
            prepare()
        end
        local count=0
        for _,name in ipairs(utils.readdir(folder,'files')) do
            if name:match('^audio%-theme%-v1%-%d+%.bmp$') then count=count+1 end
        end
        assert(count<=4,'persistent theme count exceeded budget')
    end
end)
if not ok then require('mp.msg').error(err) end
mp.add_timeout(.05,function() mp.commandv('quit',ok and 0 or 1) end)
'''.replace('PATHS', lua(paths)).replace('FIXTURE', lua(fixture)).replace('FOLDER', lua(folder)).replace('DEEP', 'true'), encoding='utf8')
    command = [str(ROOT/'build/runtime/mpv.exe'), '--config-dir='+str(ROOT/'portable_config'), '--load-scripts=no',
               '--idle=yes', '--vo=null', '--ao=null', '--script='+str(script)]
    first = subprocess.run(command, capture_output=True, timeout=30)
    if first.returncode:
        (runtime/'theme-cache-test.log').write_bytes(first.stdout+first.stderr)
    assert first.returncode == 0, 'theme cache pixel/corruption/budget regression'
    expected = hashlib.sha256(next(folder.glob('result-*.bmp')).read_bytes()).hexdigest()
    # Captured from the pre-cache generator with this fixed synthetic input.
    assert expected == 'cd75cb4e5c94894d3075a0ab604fa6b3ee7dc28563db570241399dec24aea388', 'background pixels changed'
    # Only our synthetic test cache is removed, with all producers stopped.
    for file in folder.glob('audio-theme-v1-*.bmp'):
        file.unlink()
    fixture.write_bytes(b'viewer-theme-regression\0'*128)
    script.write_text(script.read_text(encoding='utf8').replace('if true then', 'if false then'), encoding='utf8')
    processes = [subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE) for _ in range(2)]
    for process in processes:
        process.communicate(timeout=30)
        assert process.returncode == 0, 'concurrent theme publication failed'
    results = list(folder.glob('result-*.bmp'))
    assert len(results) == 3
    assert all(hashlib.sha256(file.read_bytes()).hexdigest() == expected for file in results), 'concurrent pixels differ'
    print(json.dumps(dict(pixel_equality=True, corrupt_cache_fallback=True, bounded_cache=True,
                          concurrent_publication=True, sha256=expected)))
