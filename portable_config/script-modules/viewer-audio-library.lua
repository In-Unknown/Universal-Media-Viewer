-- Bounded, asynchronous file metadata and artwork. No recursive directory walk.
local utils=require 'mp.utils'
local tools=assert(loadfile(mp.find_config_file('script-modules/viewer-tools.lua')))()
local source=assert(loadfile(mp.find_config_file('script-modules/viewer-media-source.lua')))()
local M={cache={},inflight={},epoch=0,jobs={},pending={},running=0,files={},art_pending={},art_running=0}
local paths=assert(loadfile(mp.find_config_file('script-modules/viewer-paths.lua')))()
local temp=paths.file('mpv-audio-'..mp.get_property_number('pid'))
local serial=0
local function run(args,cb)
    local id
    id=mp.command_native_async({name='subprocess',args=args,playback_only=false,capture_stdout=true,capture_stderr=true},function(ok,r)
        M.jobs[id]=nil;cb(ok and r.status==0,r)
    end);M.jobs[id]=true;return id
end
M.path=source.path
local function tags(input)
    local out={};for k,v in pairs(input or {}) do out[k:lower()]=v end;return out
end
function M.current()
    local path=M.path(mp.get_property('path',''));local t=tags(mp.get_property_native('metadata'))
    return {path=path,input=source.byte_input(path),title=t.title or mp.get_property('filename/no-ext','未命名音频'),artist=t.artist or t.album_artist or '未知艺术家',
        album=t.album,duration=mp.get_property_number('duration',0),tags=t,mode='audio'}
end
local pump
function M.probe(path,cb)
    path=M.path(path)
    local stat=utils.file_info(path);local key=path..':'..tostring(stat and stat.size)..':'..tostring(stat and stat.mtime)
    if M.cache[key] then cb(M.cache[key]);return end
    if M.inflight[key] then M.inflight[key][#M.inflight[key]+1]={cb=cb,epoch=M.epoch};return end
    M.inflight[key]={{cb=cb,epoch=M.epoch}}
    M.pending[#M.pending+1]={path=path,key=key,epoch=M.epoch};pump()
end
pump=function()
    while M.running<2 and #M.pending>0 do
        local j=table.remove(M.pending,1)
        if j.epoch==M.epoch then
            M.running=M.running+1
            source.prepare(j.path,function(input,err)
            local function complete(ok,r)
                M.running=M.running-1
                local data=ok and utils.parse_json(r.stdout or '')
                if data then
                    local f=data.format or {};local t=tags(f.tags);local audio,video,cover=false,false,nil
                    for _,s in ipairs(data.streams or {}) do
                        if s.codec_type=='audio' then audio=true
                        elseif s.codec_type=='video' then
                            if (s.disposition or {}).attached_pic==1 then cover=s.index else video=true end
                        end
                    end
                    local v={path=j.path,input=input,mode=video and 'video' or audio and 'audio' or 'image',cover=cover,
                        title=t.title,artist=t.artist or t.album_artist or '未知艺术家',
                        duration=tonumber(f.duration) or 0,album=t.album,tags=t,streams=data.streams or {},format=f}
                    if not t.title then local _,name=utils.split_path(j.path);v.title=name:gsub('%.[^.]+$','') end
                    M.cache[j.key]=v
                    for _,waiter in ipairs(M.inflight[j.key] or {}) do if waiter.epoch==M.epoch then waiter.cb(v) end end
                else
                    for _,waiter in ipairs(M.inflight[j.key] or {}) do if waiter.epoch==M.epoch then waiter.cb(nil) end end
                end
                M.inflight[j.key]=nil
                pump()
            end
            if input and j.epoch==M.epoch and tools.available() then
                run({tools.ffprobe,'-v','error','-show_format','-show_streams','-of','json',input},complete)
            else complete(false,{stderr=err}) end
            end)
        end
    end
end
local pump_art
pump_art=function()
    while M.art_running<2 and #M.art_pending>0 do
        local task=table.remove(M.art_pending,1)
        if task.epoch==M.epoch then
            M.art_running=M.art_running+1;task.run()
        else task.item.art_pending=false end
    end
end
function M.asset(item,kind,cb)
    if kind~='art' then return end
    if not tools.available() then cb(nil);return end
    if item[kind] then cb(item[kind]);return end
    if item[kind..'_pending'] then return end
    if kind=='art' and item.cover==nil then cb(nil);return end
    item[kind..'_pending']=true;serial=serial+1
    local path=temp..'-'..serial..'.png';M.files[#M.files+1]=path
    local input=item.input or source.byte_input(item.path)
    if not input then item[kind..'_pending']=false;cb(nil);return end
    local args={tools.ffmpeg,'-v','error','-nostdin','-y','-threads','1','-filter_threads','1','-i',input}
    for _,v in ipairs({'-map','0:'..item.cover,'-vf','scale=768:768:force_original_aspect_ratio=decrease','-frames:v','1','-threads','1',path}) do args[#args+1]=v end
    local epoch=M.epoch
    M.art_pending[#M.art_pending+1]={epoch=epoch,item=item,run=function()
        run(args,function(ok)
            M.art_running=M.art_running-1;item[kind..'_pending']=false
            if ok then item[kind]=path end
            if epoch==M.epoch then cb(ok and path or nil) end
            pump_art()
        end)
    end}
    pump_art()
end
function M.cancel()
    M.epoch=M.epoch+1
    for _,j in ipairs(M.pending) do M.inflight[j.key]=nil end
    M.pending={}
    for _,task in ipairs(M.art_pending) do task.item.art_pending=false end
    M.art_pending={}
end
function M.reveal(path)
    path=M.path(path)
    if utils.file_info(path) then run({'explorer.exe','/select,',path},function() end) end
end
mp.register_event('shutdown',function()
    for id in pairs(M.jobs) do mp.abort_async_command(id) end
    for _,path in ipairs(M.files) do os.remove(path) end
end)
return M
