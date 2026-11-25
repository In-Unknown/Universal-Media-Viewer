-- The source identity stays original; only decoder input becomes a live atlas.
local utils=require 'mp.utils'
local paths=assert(loadfile(mp.find_config_file('script-modules/viewer-paths.lua')))()
local metadata=assert(loadfile(mp.find_config_file('script-modules/viewer-metadata.lua')))()
local source=assert(loadfile(mp.find_config_file('script-modules/viewer-media-source.lua')))()
local content=assert(loadfile(mp.find_config_file('script-modules/viewer-content.lua')))()
local discover=assert(loadfile(mp.find_config_file('script-modules/viewer-source-playlist.lua')))()
local native=assert(loadfile(mp.find_config_file('script-modules/viewer-native.lua')))()
local helper=mp.find_config_file('windows/viewer-image-worker-v4.exe')
local vector_helper=mp.find_config_file('windows/vector-runtime/viewer-vector-worker.exe')
local tile_shader=mp.find_config_file('shaders/viewer-image-tiles.glsl')
local native_shader=mp.find_config_file('shaders/viewer-image-transform.glsl')
local job,timer,status_timer,files=nil,nil,nil,nil
local saved_pause,continue_hook,restore_geometry
local retained_shaders={}
local renderers={} -- At most three neighboring sources plus one outgoing frame.
local pool,serial={},0
local function identity(path)
    local stat=utils.file_info(path)
    return stat and (path..':'..stat.size..':'..stat.mtime)
end
local function dispose(entry)
    pool[entry.path]=nil
    if entry.job then mp.abort_async_command(entry.job);entry.job=nil end
    for _,key in ipairs({'ready','request','status','shader','error'}) do
        local path=entry[key]
        local registered=false;for _,r in ipairs(renderers) do if r.shader==path then registered=true end end
        if path and not retained_shaders[path] and not registered then os.remove(path);os.remove(path..'.pending') end
    end
end
local function owns_shader(path)
    for _,entry in pairs(pool) do if entry.shader==path then return true end end
end
local function register_renderer(entry)
    if entry.registered then return end
    if #renderers==4 then
        local installed={}
        for _,path in ipairs(mp.get_property_native('glsl-shaders',{}) or {}) do installed[path]=true end
        local victim
        for i,r in ipairs(renderers) do
            if not owns_shader(r.shader) and not installed[r.shader] then victim=i;break end
        end
        local old=table.remove(renderers,assert(victim,'Renderer bound exceeded by live sources'))
        -- Keep generated hybrids immutable. The pool and one outgoing renderer
        -- survive switching; the native path can still be using that hybrid.
        os.remove(old.shader)
    end
    entry.registered=true
    renderers[#renderers+1]=entry
end
local function allowed()
    local list=mp.get_property_native('playlist',{})
    local pos=mp.get_property_number('playlist-pos',-1)+1
    local keep={}
    for i=math.max(1,pos-1),math.min(#list,pos+1) do keep[source.path(list[i].filename)]=true end
    keep[source.path(mp.get_property('path',''))]=true
    return keep
end
local function trim()
    local keep=allowed()
    for path,entry in pairs(pool) do
        if entry~=files and (not keep[path] or entry.identity~=identity(path) or entry.error_message) then dispose(entry) end
    end
end
local function create(path,warm)
    local id=identity(path);local old=pool[path]
    if old and old.identity==id and not old.error_message then return old end
    if old then dispose(old) end
    trim()
    local m=metadata.read(path)
    -- Account source pyramids before speculative allocation. Disk readers keep
    -- at most 128 MiB; all three sessions share a 768 MiB source-cache budget.
    local bytes=(m.width or 0)*(m.height or 0)*16*4/3
    if bytes==0 then if warm then return end;bytes=512*1024^2 end
    -- Never start a multi-GiB pyramid build merely because a giant file is
    -- nearby. Once visited, its live worker and exact viewport remain pooled.
    if warm and bytes>512*1024^2 then return end
    -- Even RGB HALF needs six bytes per pixel. Only that lower bound can
    -- prove disk storage; otherwise reserve the worst-case resident allowance.
    local cost=bytes*6/16>512*1024^2 and 128*1024^2 or math.min(bytes,512*1024^2)
    local used=cost;for _,e in pairs(pool) do used=used+e.cost end
    if used>768*1024^2 then
        if warm then return end
        for _,e in pairs(pool) do if e~=files and used>768*1024^2 then used=used-e.cost;dispose(e) end end
    end
    serial=serial+1
    local stem=paths.file('large-image-'..mp.get_property_number('pid')..'-session-'..serial)
    local entry={path=path,identity=id,cost=cost,stem=stem,ready=stem..'.json',request=stem..'.view',status=stem..'.status'}
    pool[path]=entry
    local detected=content.read(path)
    local vector=(detected and (detected.format=='svg' or detected.format=='ai')) or
        (not detected and path:lower():match('%.svg$'))
    local args={vector and vector_helper or helper,'--tiles',path,entry.ready,entry.request,entry.status,
        utils.join_path(paths.cache,'image-pyramid'),tostring(mp.get_property_number('pid'))}
    if warm then args[#args+1]='prewarm' end
    entry.job=mp.command_native_async({name='subprocess',playback_only=false,capture_stderr=true,args=args},function(ok,result)
        entry.job=nil;entry.error_message=result and result.stderr or '读取进程已停止'
        if files==entry and entry.on_exit then entry.on_exit(entry.error_message) end
    end)
    return entry
end
local function toast(message)
    mp.commandv('script-message-to','viewer_feedback','toast',message)
end
local function cleanup(preserve_display)
    if timer then timer:kill();timer=nil end
    if status_timer then status_timer:kill();status_timer=nil end
    job=nil -- Neighbor sessions retain decoded pixels and their GPU shader identity.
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
        files.on_exit=nil
        if not preserve_display then dispose(files) end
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
    local path=source.path(mp.get_property('path',''))
    if not helper or path:match('^%a[%w+.-]*://') or not utils.file_info(path) then return end
    local detected=content.read(path);local ext=detected and detected.format
    if not detected and vector_helper and path:lower():match('%.svg$') then ext='svg' end
    -- TIFF's saved composite uses one decoder/presentation contract regardless
    -- of whether its height happens to cross a GPU texture-limit threshold.
    if ext~='exr' and ext~='tif' and ext~='tiff' and ext~='svg' and ext~='ai' then return end
    local m=metadata.read(path)
    discover(source,source.path(path))
    hook:defer()
    files=create(path,false)
    local stem=files.stem
    os.remove(files.request);os.remove(files.request..'.pending')
    local current=files;local continued=false
    local function done() if not continued then continued=true;continue_hook=nil;hook:cont() end end
    continue_hook=done
    local function failed(message)
        mp.msg.error('大图加载失败：'..message)
        if message:find('Insufficient disk space',1,true) then
            message='图片缓存所在磁盘空间不足。请释放安装目录所在磁盘的空间后重试。'
        elseif message:find('32 GiB',1,true) then
            message='超大图磁盘缓存达到 32 GiB 上限，或已有大图正在占用缓存。'
        elseif message:find('image disk cache',1,true) or message:find('image cache disk',1,true) then
            message='图片磁盘缓存读写失败。请检查安装目录的写入权限和磁盘空间。'
        elseif message:find('Insufficient memory',1,true) or message:find('Cannot allocate',1,true) then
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
    job=files.job
    files.on_exit=function(message)
        if files~=current then return end
        job=nil
        if timer then timer:kill();timer=nil end
        if status_timer then status_timer:kill();status_timer=nil end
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
    end
    if files.error_message then files.on_exit(files.error_message);return end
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
        register_renderer(current)
        local values={PASS_TOKEN=stem:match('([^/\\]+)$'),SOURCE_WIDTH=info.width,SOURCE_HEIGHT=info.height,IS_VECTOR=info.vector and 1 or 0,
            PACKET_LOW=info.packet_token%2048,PACKET_MID=math.floor(info.packet_token/2048)%2048,
            PACKET_HIGH=math.floor(info.packet_token/4194304),
            CACHE_WIDTH=info.cache_columns*256,CACHE_HEIGHT=info.cache_rows*256,
            TABLE_HEIGHT=math.ceil(info.page_count/1024),SLOT_COUNT=info.cache_columns*info.cache_rows,
            CACHE_COLUMNS=info.cache_columns,LEVEL_COUNT=info.level_count,PAGE_COUNT=info.page_count,
            PAGE_ZERO=string.rep('0',1024*math.ceil(info.page_count/1024)*8),
            SLOT_ZERO=string.rep('0',info.cache_columns*info.cache_rows*32),
            SLOT_GENERATION_ZERO=string.rep('0',info.cache_columns*info.cache_rows*8)}
        code=code:gsub('@([A-Z_]+)@',function(key)return tostring(assert(values[key]))end)
        -- Both packet and ordinary-image paths must live in one hook object:
        -- libplacebo SAVE/BIND intermediates are local to a shader file.
        f=assert(io.open(native_shader,'rb'));local ordinary=f:read('*a');f:close()
        local parameters={}
        for name in ordinary:gmatch('//!PARAM ([%w_]+)') do parameters[name]=true end
        ordinary=ordinary:gsub('%f[%w_][%w_]+%f[^%w_]',function(word)return parameters[word] and ('native_'..word) or word end)
        local bindings,dispatches
        ordinary,bindings=ordinary:gsub('//!DESC Viewer subpixel image transform','//!BIND VIEWER_TILED\n//!DESC Viewer subpixel image transform')
        ordinary,dispatches=ordinary:gsub('return vec4%(0%); // A native%-only renderer must never expose a transport atlas%.','return VIEWER_TILED_tex(HOOKED_pos);')
        assert(bindings==1 and dispatches==1,'Native image template lacks packet dispatcher')
        code=code..'\n'..ordinary
        if not current.shader then
            current.shader=stem..'.glsl';f=assert(io.open(current.shader,'wb'));f:write(code);f:close()
        end
        info.shader=current.shader;info.shader_prefix=current.shader:match('([^/\\]+)%.glsl$')
        info.request=current.request;info.path=path;info.active=true
        info.restore_geometry=restore_geometry or {}
        for _,k in ipairs({'keepaspect','video-unscaled','video-scale-x','video-scale-y'}) do
            if info.restore_geometry[k]==nil then info.restore_geometry[k]=mp.get_property(k) end
        end
        restore_geometry=info.restore_geometry
        native.prepare_image_window(info.logical_width or info.width,info.logical_height or info.height)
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
            elseif (state.phase=='cache-wait' or state.phase=='cache-build') and mp.get_time()-last_notice>1 then
                last_notice=mp.get_time();toast(state.phase=='cache-wait' and '正在等待图片缓存…' or '正在准备缩放细节…')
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
    retained_shaders={}
    -- Do not remove an outgoing tile renderer here. MAIN may still contain
    -- its last packed transport frame until after on_preloaded has completed.
    -- viewer-image-view keeps the hybrid hook for native frames as well.
    if not s.active then
        for _,filter in ipairs(mp.get_property_native('vf',{})) do
            if filter.label=='viewer-image-stream' then mp.commandv('vf','remove','@viewer-image-stream');break end
        end
        restore_geometry=nil
        return
    end
    mp.commandv('vf','add','@viewer-image-stream:format=primaries='..(s.primaries or 'bt.709')..':gamma=srgb:colorlevels=full:alpha=premul')
end)
mp.register_event('end-file',function(event)
    if event.reason=='quit' then return end
    -- Retain both geometry and color declaration with the last visible frame.
    -- on_preloaded replaces this labeled filter, or removes it for native input.
    cleanup(true)
end)
local warm_timer
local function prefetch()
    trim()
    if warm_timer then warm_timer:kill() end
    warm_timer=mp.add_timeout(.6,function()
        warm_timer=nil
        local current=source.path(mp.get_property('path',''))
        for path in pairs(allowed()) do
            if path~=current and not pool[path] then
                local detected=content.read(path)
                if helper and detected and (detected.format=='tif' or detected.format=='exr') then create(path,true) end
            end
        end
    end)
end
mp.register_event('file-loaded',prefetch)
mp.observe_property('playlist','native',function() if mp.get_property('path') then prefetch() end end)
mp.register_event('shutdown',function()
    if warm_timer then warm_timer:kill() end
    cleanup(true)
    for _,entry in pairs(pool) do dispose(entry) end
    for path in pairs(retained_shaders) do os.remove(path) end
    for _,entry in ipairs(renderers) do if entry.shader then os.remove(entry.shader) end end
end)
