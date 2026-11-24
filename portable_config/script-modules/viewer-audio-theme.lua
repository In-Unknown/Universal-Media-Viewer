-- Audio-only static background, decoded underneath all OSD layers. Sampling
-- bounds file I/O to 96 KiB; this is a content fingerprint, not a full-file hash.
local ffi,bit,utils=require 'ffi',require 'bit',require 'mp.utils'
local M={key='',ready=false,footer='29232D',accent={146,104,185},uploads=0}
local saved_keepaspect,saved_sub_visibility,generation,job=nil,nil,0,nil
local paths=assert(loadfile(mp.find_config_file('script-modules/viewer-paths.lua')))()
local temporary=paths.file('mpv-audio-theme-'..mp.get_property_number('pid')..'.bmp')
local path=temporary
local cache_reader
local function unpin_cache()
    if cache_reader then cache_reader:close();cache_reader=nil end
end
local cache_prefix='audio-theme-v1-'
local theme_width,theme_height=2112,1504
local function luminance_at(read_pixel)
    local function linear(v) v=v/255;return v<=.04045 and v/12.92 or ((v+.055)/1.055)^2.4 end
    local result={}
    for y=0,11 do for x=0,15 do
        local row=theme_height-1-math.floor((y+.5)*theme_height/12)
        local at=54+(row*theme_width+math.floor((x+.5)*theme_width/16))*4
        local b,g,r=read_pixel(at)
        if not r then return nil end
        result[y*16+x]=.2126*linear(r)+.7152*linear(g)+.0722*linear(b)
    end end
    return result
end
local function load_cached(file)
    local stat=utils.file_info(file)
    if not stat or stat.size~=54+theme_width*theme_height*4 then return false end
    local f=io.open(file,'rb');if not f then return false end
    local header=f:read(54)
    if not header or header:sub(1,2)~='BM' then f:close();return false end
    local function u32(at)
        local a,b,c,d=header:byte(at,at+3);return a+b*256+c*65536+d*16777216
    end
    if u32(11)~=54 or u32(15)~=40 or u32(19)~=theme_width or u32(23)~=theme_height
        or header:byte(27)~=1 or header:byte(29)~=32 or u32(31)~=0 then f:close();return false end
    local grid=luminance_at(function(at) f:seek('set',at);return (f:read(3) or ''):byte(1,3) end)
    if not grid then f:close();return false end
    -- Keep the selected file open: another instance's cache eviction must not
    -- remove it between lookup and video-add opening its decoder input.
    cache_reader=f;M.luminance=grid;path=file;return true
end
local function trim_cache(keep)
    local files={}
    for _,name in ipairs(utils.readdir(paths.cache,'files') or {}) do
        if name:match('^audio%-theme%-v1%-%d+%.bmp$') then
            local file=utils.join_path(paths.cache,name);local stat=utils.file_info(file)
            if stat then files[#files+1]={path=file,time=stat.mtime or 0} end
        end
    end
    table.sort(files,function(a,b) return a.time>b.time end)
    -- Four immutable full-resolution themes, about 49 MiB total. A file in use
    -- by another process may be locked; retry cleanup on the next cache miss.
    local retained=1
    for _,file in ipairs(files) do if file.path~=keep then
        if retained<4 then retained=retained+1 else os.remove(file.path) end
    end end
end
local palettes={{64,41,84},{34,67,63},{47,58,84},{81,52,48},{74,61,36},{51,65,78},{72,44,67},{42,65,51}}
local cache={}
local waiting,notify=false,nil
local prepared_file
local function confirm_frame()
    if not waiting then return end
    local track=mp.get_property_native('current-tracks/video') or {}
    local params=mp.get_property_native('video-params') or {}
    if track.external and track.title=='__viewer_audio_background' and params.w==2112 and params.h==1504 then
        waiting=false;M.ready=true;if notify then notify() end
    end
end
mp.observe_property('video-params','native',confirm_frame)
mp.register_event('video-reconfig',confirm_frame)
local function fingerprint(file)
    local stat=utils.file_info(file);local key=file..':'..tostring(stat and stat.size)..':'..tostring(stat and stat.mtime)
    if cache[key] then return cache[key] end
    local hash=5381
    local function feed(data) for i=1,#data do hash=bit.tobit(hash*33+data:byte(i)) end end
    local f=io.open(file,'rb')
    if f and stat then
        for _,offset in ipairs({0,math.max(0,math.floor(stat.size/2)-16384),math.max(0,stat.size-32768)}) do f:seek('set',offset);feed(f:read(32768) or '') end
        f:close();feed(tostring(stat.size))
    else if f then f:close() end;feed(file) end
    local result=tonumber(ffi.cast('uint32_t',hash));cache[key]=result;return result
end
local function ass(c) return string.format('%02X%02X%02X',c[3],c[2],c[1]) end
function M.color(t,bright)
    local c={};for i=1,3 do c[i]=math.floor(M.accent[i]*(.42+.58*t)+(bright or 0)) end
    return ass(c)
end
local function generate(file)
    local hash=fingerprint(file);M.key=tostring(hash)
    local p=palettes[hash%#palettes+1];local tint=(math.floor(hash/17)%17-8)*.35
    local neighbour=palettes[(math.floor(hash/101)%#palettes)+1]
    local mix=(math.floor(hash/1009)%1000)/5000
    local top,bottom={},{}
    for i=1,3 do top[i]=p[i]*(1-mix)+neighbour[i]*mix+tint;bottom[i]=top[i]*.46;M.accent[i]=math.min(235,math.floor(top[i]*1.8+28)) end
    M.footer=ass({math.floor(bottom[1]+4),math.floor(bottom[2]+4),math.floor(bottom[3]+4)})
    local cached=utils.join_path(paths.cache,cache_prefix..M.key..'.bmp')
    if load_cached(cached) then return end
    -- Full-resolution RGB with stable sub-code-value dithering; no ASS bands,
    -- no animated noise, and no giant bitmap uploaded on every UI update.
    local w,h=theme_width,theme_height;local bytes=w*h*4
    local buf=ffi.new('uint8_t[?]',54+bytes);local function u16(i,v) buf[i]=v%256;buf[i+1]=math.floor(v/256)%256 end
    local function u32(i,v) for n=0,3 do buf[i+n]=math.floor(v/256^n)%256 end end
    buf[0]=66;buf[1]=77;u32(2,54+bytes);u32(10,54);u32(14,40);u32(18,w);u32(22,h);u16(26,1);u16(28,32);u32(34,bytes)
    local xlight={};for x=0,w-1 do xlight[x]=1-.09*((x-w*.45)/(w*.7))^2 end
    local state=bit.tobit(hash)
    for y=0,h-1 do
        local t=y/(h-1);local glow=math.sin(math.pi*t)*.04
        local rgb={};for i=1,3 do rgb[i]=bottom[i]+(top[i]-bottom[i])*t end
        for x=0,w-1 do
            state=bit.bxor(state,bit.lshift(state,13));state=bit.bxor(state,bit.rshift(state,17));state=bit.bxor(state,bit.lshift(state,5))
            local noise=bit.band(state,65535)/65535-.5
            local k=54+(y*w+x)*4;local light=xlight[x]+glow
            buf[k]=math.floor(rgb[3]*light+noise+.5);buf[k+1]=math.floor(rgb[2]*light+noise+.5);buf[k+2]=math.floor(rgb[1]*light+noise+.5);buf[k+3]=255
        end
    end
    -- Match viewer-contrast's 16x12 grid directly from the generated bitmap.
    -- BMP rows are bottom-up; the contrast grid is in displayed top-down order.
    M.luminance=luminance_at(function(at) return buf[at],buf[at+1],buf[at+2] end)
    local f=assert(io.open(temporary,'wb'));f:write(ffi.string(buf,54+bytes));f:close()
    -- Publish complete bytes atomically. Concurrent launches may race to create
    -- the same deterministic theme, but never expose a partially written BMP.
    if os.rename(temporary,cached) then path=cached;cache_reader=io.open(cached,'rb');trim_cache(cached)
    elseif load_cached(cached) then os.remove(temporary)
    else path=temporary end
end
-- Attach the replacement frame while mpv is still in on_preloaded. Releasing
-- that hook only after video-add completes gives the VO a video track from its
-- first frame; it never switches to an empty canvas between two songs.
function M.prepare(file,finished)
    unpin_cache()
    generation=generation+1;local token=generation;M.ready=false;waiting=false;notify=nil;prepared_file=file
    if saved_keepaspect==nil then saved_keepaspect=mp.get_property_native('keepaspect',true) end
    if saved_sub_visibility==nil then saved_sub_visibility=mp.get_property_native('sub-visibility',true) end
    if job then mp.abort_async_command(job);job=nil end
    local ok,err=pcall(generate,file)
    if not ok then mp.msg.warn('Audio theme: '..tostring(err));finished();return end
    mp.set_property_native('keepaspect',false)
    mp.set_property_native('sub-visibility',false)
    waiting=true
    job=mp.command_native_async({'video-add',path,'select','__viewer_audio_background','und',true},function(success)
        if token==generation then
            job=nil;M.uploads=M.uploads+1
            if success then confirm_frame() else waiting=false end
            if notify then notify() end
        end
        finished()
    end)
end
function M.apply(file,changed)
    if prepared_file==file then
        notify=changed;confirm_frame();changed()
    else
        M.prepare(file,function() notify=changed;confirm_frame();changed() end)
    end
end
function M.clear()
    unpin_cache()
    generation=generation+1;waiting=false;notify=nil;prepared_file=nil;if job then mp.abort_async_command(job);job=nil end
    for _,track in ipairs(mp.get_property_native('track-list') or {}) do
        if track.external and track.title=='__viewer_audio_background' then mp.commandv('video-remove',track.id) end
    end
    if saved_keepaspect~=nil then mp.set_property_native('keepaspect',saved_keepaspect);saved_keepaspect=nil end
    if saved_sub_visibility~=nil then mp.set_property_native('sub-visibility',saved_sub_visibility);saved_sub_visibility=nil end
    M.ready=false;M.key=''
end
mp.register_event('shutdown',function() unpin_cache();os.remove(temporary) end)
return M
