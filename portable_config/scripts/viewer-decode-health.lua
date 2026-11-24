-- Exact per-frame FFmpeg evidence stays in JSONL; the UI receives compact runs.
local utils,bit,ffi=require 'mp.utils',require 'bit',require 'ffi'
ffi.cdef[[int __stdcall SHCreateDirectoryExW(void *,const wchar_t *,void *);
int __stdcall MultiByteToWideChar(unsigned int,unsigned long,const char *,int,wchar_t *,int);
int __stdcall MoveFileExW(const wchar_t *,const wchar_t *,unsigned long);]]
local shell,kernel=ffi.load('shell32'),ffi.load('kernel32')
local helper=mp.find_config_file('windows/decode-scan-v3.exe')
local media_source=assert(loadfile(mp.find_config_file('script-modules/viewer-media-source.lua')))()
local cache=utils.join_path(mp.find_config_file('windows'),'../cache/decode-health'):gsub('/','\\')
local job,path,offset,generation=nil,nil,0,0
local state,bins={},{}
local masks,coverage,gaps={},{},{}
local priority_job,priority_path,priority_offset,priority_finished,priority_range=nil,nil,0,false,nil
local priority_epoch=0
local finished,failed,staging,manifest,signature,cached_path
local count=16384
local function cover(first,last)
    if not state.duration or last<=first then return end
    coverage[#coverage+1]={math.max(0,first),math.min(state.duration,last)}
    table.sort(coverage,function(a,b) return a[1]<b[1] end)
    local merged={}
    for _,r in ipairs(coverage) do
        local prev=merged[#merged]
        if prev and r[1]<=prev[2]+.001 then prev[2]=math.max(prev[2],r[2]) else merged[#merged+1]=r end
    end
    coverage=merged
end
local function evidence(event)
    if not event.severity or (state.duration or 0)<=0 then return end
    if event.type=='gap' then
        local first,last=math.max(0,event.pts),math.min(state.duration,event.pts+event.duration)
        if last>first then
            gaps[#gaps+1]={first,last}
            table.sort(gaps,function(a,b) return a[1]<b[1] end)
            local merged={}
            for _,r in ipairs(gaps) do
                local prev=merged[#merged]
                if prev and r[1]<=prev[2]+.001 then prev[2]=math.max(prev[2],r[2]) else merged[#merged+1]=r end
            end
            gaps=merged
        end
    end
    local mask=event.type=='packet' and 16 or event.type=='decode-failure' and 32 or event.flags or 0
    if event.type=='frame' and event.corrupt==1 then mask=bit.bor(mask,64) end
    local first=math.max(0,math.floor(event.pts/state.duration*count))
    local last=math.min(count-1,math.max(first,math.ceil((event.pts+event.duration)/state.duration*count)-1))
    for i=first,last do bins[i]=math.max(bins[i] or 0,event.severity);masks[i]=bit.bor(masks[i] or 0,mask) end
end
local function wide(value)
    local n=kernel.MultiByteToWideChar(65001,0,value,-1,nil,0)
    local result=ffi.new('wchar_t[?]',n);kernel.MultiByteToWideChar(65001,0,value,-1,result,n)
    return result
end
local function trim_cache()
    local entries,total={},0
    for _,name in ipairs(utils.readdir(cache,'files') or {}) do
        if name:match('%.jsonl$') and not name:find('.partial.',1,true) then
            local file=utils.join_path(cache,name);local info=utils.file_info(file)
            if info then entries[#entries+1]={path=file,size=info.size,time=info.mtime};total=total+info.size end
        end
    end
    table.sort(entries,function(a,b) return a.time<b.time end)
    for i,entry in ipairs(entries) do
        if total<=256*1024*1024 and #entries-i+1<=128 then break end
        if entry.path~=cached_path and os.remove(entry.path) then
            os.remove(entry.path..'.source');total=total-entry.size
        end
    end
end
local function publish()
    local runs={};local start,value,mask
    for i=0,count do
        local v=bins[i] or 0
        local m=masks[i] or 0
        if v~=value or m~=mask then
            if value and value>0 then runs[#runs+1]={start/count,i/count,value,mask} end
            start,value,mask=i,v,m
        end
    end
    state.coverage={}
    for _,r in ipairs(coverage) do if (state.duration or 0)>0 then state.coverage[#state.coverage+1]={r[1]/state.duration,r[2]/state.duration} end end
    state.gaps=gaps;state.runs=runs;mp.set_property_native('user-data/viewer/decode-health',state)
end
local function read()
    if not path then return end
    local f=io.open(path,'rb')
    if not f then
        if finished then finished=false;state.status='unavailable';state.reason='evidence unavailable';publish() end
        return
    end
    f:seek('set',offset)
    local readbytes,invalid=0,false
    while readbytes<262144 do
        local before=f:seek();local line=f:read('*l');if not line then break end
        local event=utils.parse_json(line)
        if not event then f:seek('set',before);invalid=true;break end
        readbytes=readbytes+#line+1
        if event.type=='header' then state.fps=event.fps
        elseif event.severity and state.duration>0 then
            evidence(event)
        elseif event.type=='progress' or event.type=='complete' then
            state.scanned=event['until'];state.frames=event.frames
            if (event.frames or 0)>0 then cover(event.from or 0,event['until'] or 0) end
            if event.type=='complete' then
                state.status=event.frames==0 and 'unavailable' or event.read_error==0 and 'complete' or 'partial'
                if event.frames==0 then state.reason='no decodable frames' end
                state.errors=event.errors;state.unplaced=event.unplaced;state.read_error=event.read_error
            end
        elseif event.type=='unavailable' then state.status='unavailable';state.reason=event.reason end
    end
    offset=f:seek();local at_end=f:read(1)==nil or (finished and invalid);f:close()
    if at_end and finished then
        if state.status=='scanning' then state.status=failed and 'unavailable' or 'partial' end
        if staging then
            -- Only completed evidence is shared; each player writes its own temporary file.
            if state.status=='complete' then
                local meta_path=path..'.source'
                if kernel.MoveFileExW(wide(path),wide(cached_path),1)~=0 then
                    local meta=io.open(meta_path,'wb')
                    if meta then meta:write(signature);meta:close();kernel.MoveFileExW(wide(meta_path),wide(manifest),1) end
                    path=cached_path;state.evidence=path
                end
                trim_cache()
            end
            staging=false
        end
        finished=false
    end
    if readbytes>0 or at_end then publish() end
end
local function stop_priority()
    priority_epoch=priority_epoch+1
    if priority_job then mp.abort_async_command(priority_job) end
    if priority_path then os.remove(priority_path) end
    priority_job,priority_path,priority_finished,priority_range=nil,nil,false,nil;priority_offset=0
end
local function read_priority()
    if not priority_path then return end
    local f=io.open(priority_path,'rb');if not f then return end
    f:seek('set',priority_offset);local bytes=0
    while bytes<262144 do
        local at=f:seek();local line=f:read('*l');if not line then break end
        local e=utils.parse_json(line);if not e then f:seek('set',at);break end
        bytes=bytes+#line+1;evidence(e)
        if (e.type=='progress' or e.type=='complete') and (e.frames or 0)>0 then cover(e.from or priority_range[1],e['until'] or priority_range[1]) end
    end
    priority_offset=f:seek();local done=f:read(1)==nil;f:close()
    if bytes>0 then publish() end
    if done and priority_finished then stop_priority() end
end
local function prioritize()
    if not state.source or state.status=='complete' or (state.duration or 0)<=0 then return end
    local pos=mp.get_property_number('time-pos',0)
    for _,r in ipairs(coverage) do if pos>=r[1] and math.min(state.duration,pos+2)<=r[2] then return end end
    if pos<1 and not priority_job then return end -- full scan already starts here
    if priority_range and pos>=priority_range[1] and pos+2<priority_range[2] then return end
    stop_priority();local token=priority_epoch
    priority_range={math.max(0,pos-5),math.min(state.duration,pos+15)}
    priority_path=cached_path..'.near.'..utils.getpid()..'.'..generation..'.'..token
    state.priority={start=priority_range[1],finish=priority_range[2]};publish()
    priority_job=mp.command_native_async({name='subprocess',args={helper,state.input or state.source,priority_path,tostring(priority_range[1]),tostring(priority_range[2]-priority_range[1]),tostring(state.duration)},playback_only=false,capture_stdout=true,capture_stderr=true},function()
        if token~=priority_epoch then return end
        priority_job=nil;priority_finished=true;read_priority()
    end)
end
local function cancel()
    generation=generation+1
    if job then mp.abort_async_command(job);job=nil end
    stop_priority()
    -- The aborted process may still be closing its handle; never reuse its filename.
    if staging and path then os.remove(path) end
    path=nil;offset=0;bins={};masks={};coverage={};gaps={};finished=false;failed=false;staging=false
    state={status='unknown',runs={}};publish()
end
local function begin(input)
    if not helper or mp.get_property_native('user-data/viewer/mode')~='video' then return end
    local file=mp.get_property('path','');if file:match('^%a[%w+.-]*://') then return end
    if not file:match('^%a:[/\\]') then file=utils.join_path(mp.get_property('working-directory',''),file) end
    local stat=utils.file_info(file);if not stat then return end
    if not input then
        local token=generation
        media_source.prepare(file,function(resolved)
            if token==generation and resolved then begin(resolved) end
        end)
        return
    end
    signature=file..':'..stat.size..':'..stat.mtime..':health-v9-content'
    local h=5381;for i=1,#signature do h=bit.tobit(h*33+signature:byte(i)) end
    local id=string.format('%08x',tonumber(ffi.cast('uint32_t',h)))
    local length=kernel.MultiByteToWideChar(65001,0,cache,-1,nil,0)
    local wide=ffi.new('wchar_t[?]',length);kernel.MultiByteToWideChar(65001,0,cache,-1,wide,length)
    shell.SHCreateDirectoryExW(nil,wide,nil)
    cached_path=utils.join_path(cache,id..'.jsonl');path=cached_path;offset=0;bins={}
    state={status='scanning',duration=mp.get_property_number('duration',0),scanned=0,source=file,input=input,evidence=path,runs={}}
    manifest=path..'.source';local f=io.open(manifest,'rb');local prior=f and f:read('*a');if f then f:close() end
    if prior==signature and utils.file_info(path) then finished=true;read();return end
    path=utils.join_path(cache,id..'.partial.'..utils.getpid()..'.'..generation..'.jsonl')
    state.evidence=path;staging=true;finished=false;failed=false
    local token=generation
    job=mp.command_native_async({name='subprocess',args={helper,input,path,tostring(state.duration)},playback_only=false,capture_stdout=true,capture_stderr=true},function(ok,r)
        if token~=generation then return end
        job=nil;finished=true;failed=not ok or not r or r.status~=0;read()
    end)
    publish()
    prioritize()
end
mp.register_event('start-file',cancel)
mp.register_event('file-loaded',function()
    local token=generation
    mp.add_timeout(.2,function() if token==generation then begin() end end)
end)
mp.register_event('seek',function()
    local token=generation;mp.add_timeout(.12,function() if token==generation then prioritize() end end)
end)
mp.add_periodic_timer(.1,function()
    if job or finished then read() end
    if priority_job or priority_finished then read_priority() end
end)
mp.register_event('shutdown',cancel)
