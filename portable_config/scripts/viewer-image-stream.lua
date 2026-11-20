-- The source identity stays original; only decoder input becomes a live atlas.
local utils=require 'mp.utils'
local paths=assert(loadfile(mp.find_config_file('script-modules/viewer-paths.lua')))()
local metadata=assert(loadfile(mp.find_config_file('script-modules/viewer-metadata.lua')))()
local source=assert(loadfile(mp.find_config_file('script-modules/viewer-media-source.lua')))()
local discover=assert(loadfile(mp.find_config_file('script-modules/viewer-source-playlist.lua')))()
local native=assert(loadfile(mp.find_config_file('script-modules/viewer-native.lua')))()
local helper=mp.find_config_file('windows/viewer-image-worker-v4.exe')
local tile_shader=mp.find_config_file('shaders/viewer-image-tiles.glsl')
local job,timer,status_timer,files,epoch=nil,nil,nil,nil,0
local saved_pause,continue_hook,restore_geometry
local retained_shaders={}
local function toast(message)
    mp.commandv('script-message-to','viewer_feedback','toast',message)
end
local function cleanup(preserve_display)
    epoch=epoch+1
    if timer then timer:kill();timer=nil end
    if status_timer then status_timer:kill();status_timer=nil end
    if job then mp.abort_async_command(job);job=nil end
    local resume_hook=continue_hook;continue_hook=nil
    if restore_geometry and not preserve_display then
        for k,v in pairs(restore_geometry) do mp.set_property(k,v) end
    end
    if not preserve_display then restore_geometry=nil end
    if files then
        if preserve_display and files.shader then retained_shaders[files.shader]=true end
        if not preserve_display and files.shader then
            local shaders={}
            for _,p in ipairs(mp.get_property_native('glsl-shaders',{}) or {}) do
                if p~=files.shader then shaders[#shaders+1]=p end
            end
            mp.set_property_native('glsl-shaders',shaders)
        end
        for _,p in pairs(files) do
            if not retained_shaders[p] then os.remove(p);os.remove(p..'.pending') end
        end
    end
    files=nil
    mp.set_property_native('user-data/viewer/image-stream',{})
    mp.set_property_native('user-data/viewer/image-stream-status',{})
    if saved_pause~=nil then mp.set_property_native('pause',saved_pause);saved_pause=nil end
    if resume_hook then resume_hook() end
end
local function read(path)
    local f=io.open(path,'rb');if not f then return end
    local data=f:read(4096);f:close();return utils.parse_json(data)
end
mp.add_hook('on_load',8,function(hook)
    cleanup(true)
    local path=mp.get_property('path','')
    local ext=path:lower():match('%.([^./\\]+)$')
    if not helper or path:match('^%a[%w+.-]*://') or not utils.file_info(path) then return end
    -- TIFF's saved composite uses one decoder/presentation contract regardless
    -- of whether its height happens to cross a GPU texture-limit threshold.
    if ext~='exr' and ext~='tif' and ext~='tiff' then return end
    local m=metadata.read(path)
    discover(source,source.path(path))
    hook:defer()
    local token=epoch;local stem=paths.file('large-image-'..mp.get_property_number('pid')..'-'..token)
    files={ready=stem..'.json',request=stem..'.view',status=stem..'.status'}
    local current=files;local continued=false
    local function done() if not continued then continued=true;continue_hook=nil;hook:cont() end end
    continue_hook=done
    local function failed(message)
        mp.msg.error('大图加载失败：'..message)
        if message:find('Insufficient memory',1,true) or message:find('Cannot allocate',1,true) then
            message='可用内存不足。请关闭其他大图后重新打开。'
        end
        mp.set_property_native('user-data/viewer/image-stream-status',{phase='error',message=message})
        if not continued then
            -- A valid, static error canvas keeps mpv on this playlist entry even
            -- when the decoder never starts. An empty stream would auto-advance.
            current.error=stem..'.ppm'
            local f=io.open(current.error,'wb')
            if f then f:write('P6\n2 2\n255\n'..string.rep(string.char(32,32,32),4));f:close() end
            mp.set_property_native('user-data/viewer/image-stream',{failed=true,path=path})
            mp.set_property('file-local-options/image-display-duration','inf')
            mp.set_property('stream-open-filename',current.error)
            done()
        end
    end
    mp.set_property('file-local-options/keep-open','always')
    -- Directory membership is independent of decoder success; the static error
    -- canvas and keep-open policy prevent unintended advancement.
    mp.set_property_native('user-data/viewer/image-stream',{loading=true,path=path})
    job=mp.command_native_async({name='subprocess',playback_only=false,capture_stderr=true,
        args={helper,'--tiles',path,current.ready,current.request,current.status,
            utils.join_path(paths.cache,'image-pyramid'),tostring(mp.get_property_number('pid'))}},function(ok,result)
        if token~=epoch then return end
        job=nil
        if timer then timer:kill();timer=nil end
        if status_timer then status_timer:kill();status_timer=nil end
        local message=result and result.stderr or '读取进程已停止'
        if not continued and (ext=='tif' or ext=='tiff') and
            math.max(m.width or math.huge,m.height or math.huge)<=16000 and
            message:find('Large TIFF requires top-left scanline RGB/RGBA',1,true) then
            -- Keep native support for small grayscale/CMYK/oriented TIFFs that
            -- the RGB composite worker does not implement. Decode/color errors
            -- are not treated as capability fallback.
            mp.msg.verbose('TIFF layout uses the native decoder')
            cleanup(true)
            return
        end
        failed(message~='' and message or '读取进程已停止')
    end)
    local started=mp.get_time();local notice=0
    timer=mp.add_periodic_timer(.05,function()
        local info=read(current.ready)
        if not info then
            if mp.get_time()-started>.75 and mp.get_time()-notice>1 then
                local state=read(current.status)
                toast(state and state.progress and string.format('正在读取图片…%d%%',math.floor(state.progress*100)) or '正在读取图片…')
                notice=mp.get_time()
            end
            if mp.get_time()-started>180 and job then mp.abort_async_command(job) end
            return
        end
        if info.protocol~=5 or not info.packet_token or info.encoding~='extended-srgb-f32-premul' then
            mp.abort_async_command(job);failed('不兼容的图片读取协议');return
        end
        timer:kill();timer=nil
        local f=assert(io.open(tile_shader,'rb'));local code=f:read('*a');f:close()
        local values={PASS_TOKEN=stem:match('([^/\\]+)$'),SOURCE_WIDTH=info.width,SOURCE_HEIGHT=info.height,
            PACKET_LOW=info.packet_token%2048,PACKET_MID=math.floor(info.packet_token/2048)%2048,
            PACKET_HIGH=math.floor(info.packet_token/4194304),
            CACHE_WIDTH=info.cache_columns*256,CACHE_HEIGHT=info.cache_rows*256,
            TABLE_HEIGHT=math.ceil(info.page_count/1024),SLOT_COUNT=info.cache_columns*info.cache_rows,
            CACHE_COLUMNS=info.cache_columns,LEVEL_COUNT=info.level_count,PAGE_COUNT=info.page_count,
            PAGE_ZERO=string.rep('0',1024*math.ceil(info.page_count/1024)*32),
            SLOT_ZERO=string.rep('0',info.cache_columns*info.cache_rows*32)}
        code=code:gsub('@([A-Z_]+)@',function(key)return tostring(assert(values[key]))end)
        current.shader=stem..'.glsl';f=assert(io.open(current.shader,'wb'));f:write(code);f:close()
        info.shader=current.shader;info.shader_prefix=current.shader:match('([^/\\]+)%.glsl$')
        info.request=current.request;info.path=path;info.active=true
        info.restore_geometry=restore_geometry or {}
        for _,k in ipairs({'keepaspect','video-unscaled','video-scale-x','video-scale-y'}) do
            if info.restore_geometry[k]==nil then info.restore_geometry[k]=mp.get_property(k) end
        end
        restore_geometry=info.restore_geometry
        native.prepare_image_window(info.width,info.height)
        mp.set_property_native('user-data/viewer/image-stream',info)
        for k,v in pairs({
            demuxer='rawvideo',['demuxer-rawvideo-w']=info.atlas_width,
            ['demuxer-rawvideo-h']=info.atlas_height,['demuxer-rawvideo-mp-format']='gbrapf32',
            ['demuxer-rawvideo-size']=info.frame_bytes,
            ['demuxer-rawvideo-fps']=60,['demuxer-readahead-secs']=0,
            ['demuxer-max-bytes']=info.frame_bytes*2,['demuxer-max-back-bytes']=0,cache='no',
            ['audio']='no',['untimed']='yes',['video-sync']='desync',
            ['framedrop']='no',['interpolation']='no',
            ['vd-lavc-threads']=1,
        }) do mp.set_property('file-local-options/'..k,tostring(v)) end
        -- File-local geometry is restored by mpv before end-file/quit handlers,
        -- while the last VO frame is still visible. Own its lifetime explicitly.
        for k,v in pairs({keepaspect='no',['video-unscaled']='no',['video-scale-x']=1,['video-scale-y']=1}) do
            mp.set_property(k,tostring(v))
        end
        saved_pause=mp.get_property_native('pause',false);mp.set_property_native('pause',false)
        mp.set_property('stream-open-filename',info.url)
        local last_state,last_notice,complete=nil,0,false
        status_timer=mp.add_periodic_timer(.05,function()
            local state=read(current.status)
            if not state then return end
            local key=utils.format_json(state)
            if key~=last_state then
                last_state=key;mp.set_property_native('user-data/viewer/image-stream-status',state)
            end
            if (state.phase=='decode' or state.phase=='pyramid') and mp.get_time()-last_notice>1 then
                last_notice=mp.get_time();toast(string.format('正在准备大图细节…%d%%',math.floor((state.progress or 0)*100)))
            elseif state.phase=='error' then
                if not complete then toast('大图细节读取失败；未切换文件');complete=true end
            elseif state.phase=='viewport' and not complete then
                complete=true
            end
        end)
        done()
    end)
end)
mp.add_hook('on_preloaded',40,function()
    local s=mp.get_property_native('user-data/viewer/image-stream',{})
    local shaders={}
    for _,path in ipairs(mp.get_property_native('glsl-shaders',{}) or {}) do
        if not retained_shaders[path] then shaders[#shaders+1]=path end
    end
    local retiring=retained_shaders
    local had_retained=next(retiring)~=nil
    retained_shaders={}
    if not s.active then
        for _,filter in ipairs(mp.get_property_native('vf',{})) do
            if filter.label=='viewer-image-stream' then mp.commandv('vf','remove','@viewer-image-stream');break end
        end
        if had_retained then mp.set_property_native('glsl-shaders',shaders) end
        for path in pairs(retiring) do os.remove(path) end
        if restore_geometry then
            for k,v in pairs(restore_geometry) do mp.set_property(k,v) end
            restore_geometry=nil
        end
        return
    end
    -- Install the data consumer before the first packet reaches the VO. Camera
    -- initialization only updates uniforms; it must not recreate GPU storage.
    table.insert(shaders,1,s.shader)
    mp.set_property_native('glsl-shaders',shaders)
    for path in pairs(retiring) do os.remove(path) end
    mp.commandv('vf','add','@viewer-image-stream:format=primaries='..(s.primaries or 'bt.709')..':gamma=srgb:colorlevels=full:alpha=premul')
end)
mp.register_event('end-file',function(event)
    if event.reason=='quit' then return end
    -- Retain both geometry and color declaration with the last visible frame.
    -- on_preloaded replaces this labeled filter, or removes it for native input.
    cleanup(true)
end)
mp.register_event('shutdown',function()
    cleanup(true)
    for path in pairs(retained_shaders) do os.remove(path) end
end)
