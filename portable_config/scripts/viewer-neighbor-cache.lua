-- Bounded, original-byte read-ahead for current/adjacent comparison sources.
-- Images with region readers own their decoded sessions in viewer-image-stream.
local utils=require 'mp.utils'
local source=assert(loadfile(mp.find_config_file('script-modules/viewer-media-source.lua')))()
local content=assert(loadfile(mp.find_config_file('script-modules/viewer-content.lua')))()
local tools=assert(loadfile(mp.find_config_file('script-modules/viewer-tools.lua')))()
local region={tif=true,tiff=true,exr=true,ai=true,svg=true}
local entries,positions={},{}
local current,loaded,timer,running=nil,false,nil,nil
local natural_advance=false
local function fingerprint(path)
    local s=utils.file_info(path)
    return s and s.is_file and tostring(s.size)..':'..tostring(s.mtime)
end
local function desired()
    local result={}
    local list=mp.get_property_native('playlist',{})
    local pos=mp.get_property_number('playlist-pos',-1)+1
    for i=math.max(1,pos-1),math.min(#list,pos+1) do
        local path=source.path(list[i].filename)
        if not path:match('^%a[%w+.-]*://') then result[path]=true end
    end
    if current then result[current]=true end
    return result
end
local function publish()
    local rows={}
    for path,e in pairs(entries) do rows[#rows+1]={path=path,ready=e.ready or false,position=e.position or 0} end
    mp.set_property_native('user-data/viewer/neighbor-cache',{entries=rows,byte_limit_mib=144,window_seconds=3})
end
local pump
local function refresh()
    local keep=desired()
    if running and not keep[running.path] then
        if running.id then mp.abort_async_command(running.id) end
        if running.timeout then running.timeout:kill() end
        running=nil
    end
    for path in pairs(entries) do if not keep[path] then entries[path]=nil;positions[path]=nil end end
    for path in pairs(keep) do
        local id=fingerprint(path)
        local detected=content.read(path)
        if id and not (detected and region[detected.format]) then
            local entry=entries[path]
            if not entry or entry.identity~=id then
                if entry then positions[path]=nil end
                entries[path]={identity=id,position=positions[path] or 0}
            elseif entry.ready and mp.get_time()-(entry.warmed_at or 0)>90 then entry.ready=false;entry.failed=false end
        end
    end
    if running and entries[running.path]~=running.entry then
        if running.id then mp.abort_async_command(running.id) end
        if running.timeout then running.timeout:kill() end
        running=nil
    end
    publish();pump()
end
pump=function()
    if running or not loaded or not tools.available() then return end
    local path,e
    -- Read neighbors first; the current decoder already warms its own source.
    for p,item in pairs(entries) do if p~=current and not item.ready and not item.failed then path,e=p,item;break end end
    if not e then return end
    local task={path=path,entry=e};running=task
    source.prepare(path,function(input)
        if running~=task then return end
        if entries[path]~=e then running=nil;pump();return end
        if not input then e.failed=true;running=nil;publish();pump();return end
        local args={tools.ffmpeg,'-v','error','-nostdin','-threads','1','-ss',tostring(math.max(0,(e.position or 0)-.5)),
            '-i',input,'-t','3','-map','0:v?','-map','0:a?','-c','copy','-f','null','-'}
        task.id=mp.command_native_async({name='subprocess',playback_only=false,capture_stdout=true,capture_stderr=true,args=args},function(ok,result)
            if running~=task then return end
            if task.timeout then task.timeout:kill() end
            running=nil
            if entries[path]==e then e.input=input;e.ready=ok and result and result.status==0;e.failed=not e.ready;e.warmed_at=mp.get_time() end
            publish();pump()
        end)
        task.timeout=mp.add_timeout(8,function()
            if running~=task then return end
            mp.abort_async_command(task.id);running=nil;e.failed=true;publish();pump()
        end)
    end)
end
mp.add_hook('on_load',10,function()
    loaded=false
    local path=source.path(mp.get_property('path',''))
    current=not path:match('^%a[%w+.-]*://') and path or nil
    local e=current and entries[current]
    local resume=not natural_advance;natural_advance=false
    -- A decoder hook can select a generated image, error canvas or tile stream.
    -- Its demuxer options belong to that input and must travel with it.
    local selected=mp.get_property('stream-open-filename','')
    if selected~='' and selected~=mp.get_property('path','') then return end
    if not e or e.identity~=fingerprint(current) then return end
    -- Stream URLs remain source-identity-neutral; mpv still owns decoding.
    if e.ready and e.input and source.byte_input(current)==e.input
        and mp.get_time()-(e.warmed_at or 0)<90 then
        mp.set_property('stream-open-filename',e.input)
    end
    local position=positions[current]
    if resume and position and position>0 and mp.get_property('options/start','none')=='none' then
        mp.set_property('file-local-options/start',tostring(position))
    end
end)
mp.register_event('file-loaded',function()
    loaded=true
    if timer then timer:kill() end
    timer=mp.add_timeout(.5,refresh)
end)
mp.observe_property('playlist','native',function()
    if loaded then if timer then timer:kill() end;timer=mp.add_timeout(.5,refresh) end
end)
mp.observe_property('time-pos','number',function(_,pos)
    if not loaded or not current then return end
    if pos and mp.get_property_native('user-data/viewer/mode')~='image' then
        positions[current]=pos
        local e=entries[current]
        if e then e.position=pos;e.ready=false;e.failed=false end
    end
end)
mp.register_event('end-file',function(event)
    loaded=false;natural_advance=event.reason=='eof'
    if natural_advance and current then
        positions[current]=nil
        local e=entries[current];if e then e.position=0;e.ready=false;e.failed=false end
    end
end)
mp.register_event('shutdown',function()
    if timer then timer:kill() end
    if running and running.id then mp.abort_async_command(running.id) end
end)
