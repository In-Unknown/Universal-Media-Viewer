-- gpu-next's native zoom rounds source crops and destination rectangles.
-- Keep those fixed and transform the original image in a resizable MAIN hook.
local M={active=false,z=0}
local function set_property(key,value)
    if mp.get_property(key)~=tostring(value) then mp.set_property(key,value) end
end
local function set_number(key,value)
    if mp.get_property_number(key)~=value then mp.set_property_number(key,value) end
end
local shader=mp.find_config_file('shaders/viewer-image-transform.glsl')
local prefix='viewer-image-transform/'
local default_shader=shader

local stream,stream_timer,stream_pending,stream_serial
local saved,original_opts,canvas,ratio,rotation,source_width,source_height
local image_fit=assert(loadfile(mp.find_config_file('script-modules/viewer-image-fit.lua')))()
local auto_view
local limit_x,limit_y,crop_edge
local function oriented_size()
    if rotation%180==90 then return source_height,source_width end
    return source_width,source_height
end
local function update_screen()
    local w=mp.get_property_number('display-width')
    local h=mp.get_property_number('display-height')
    if not w or not h or w<=0 or h<=0 then
        local screen=mp.get_property_native('user-data/viewer/image-screen',{})
        w,h=screen.w,screen.h
    end
    limit_x,limit_y=image_fit.limit(w),image_fit.limit(h)
    local iw,ih=oriented_size()
    crop_edge=image_fit.edge(iw,ih,limit_x,limit_y)
end
local utils=require 'mp.utils'
local poses,pose_serial={},0
local view_path,view_identity
local function source_identity(path)
    local stat=path and utils.file_info(path)
    return stat and tostring(stat.size)..':'..tostring(stat.mtime)
end
local motion_hz
local debug_info=mp.get_property_native('user-data/viewer/debug-info',false)
mp.observe_property('user-data/viewer/debug-info','bool',function(_,value) debug_info=value end)
local properties={'keepaspect','video-unscaled','video-scale-x','video-scale-y','video-zoom','video-pan-x','video-pan-y','video-align-x','video-align-y','screenshot-sw','interpolation-preserve'}
local function viewport(d)
    local function margin(side,size)
        return math.floor(size*mp.get_property_number('video-margin-ratio-'..side,0)+.5)
    end
    local x,y=margin('left',d.w),margin('top',d.h)
    return {x=x,y=y,w=math.max(1,d.w-x-margin('right',d.w)),h=math.max(1,d.h-y-margin('bottom',d.h))}
end
function M.aspect() return ratio and ((rotation%180==90) and 1/ratio or ratio) end
function M.window_fit()
    if not ratio then return end
    local width,height=oriented_size()
    return image_fit.window(width,height,crop_edge)
end
function M.geometry()
    if not M.active or not canvas then return end
    local aspect=M.aspect()
    local h=(crop_edge and math.max or math.min)(canvas.h,canvas.w/aspect)*2^M.z
    return canvas.x+M.nx*canvas.w,canvas.y+M.ny*canvas.h,h*aspect,h
end
function M.bounds() return canvas end
function M.is_stream() return stream~=nil end
local motion=assert(loadfile(mp.find_config_file('script-modules/viewer-motion.lua')))()
function M.end_motion()
    motion.present(false);motion_hz=nil
end
function M.begin_motion()
    motion_hz=motion_hz or motion.rate()
    motion.present(true)
    return motion_hz
end

local function publish()
    if not M.active or not canvas then return end
    local cx,cy,w,h=M.geometry()
    local x,y,sx,sy=M.nx,M.ny,w/canvas.w,h/canvas.h
    -- The MAIN texture precedes libplacebo's final clockwise output rotation.
    if rotation==90 then x,y,sx,sy=y,1-x,sy,sx
    elseif rotation==180 then x,y=1-x,1-y
    elseif rotation==270 then x,y,sx,sy=1-y,x,sy,sx end
    local opts=mp.get_property_native('glsl-shader-opts',{}) or {}
    local before=utils.format_json(opts)
    for key,value in pairs({center_x=x,center_y=y,span_x=sx,span_y=sy}) do
        opts[prefix..key]=string.format('%.12g',value)
    end
    do
        local left,top,right,bottom=canvas.x,canvas.y,canvas.right,canvas.bottom
        local width,height=canvas.w,canvas.h
        if rotation==90 then left,top,right,bottom=top,right,bottom,left;width,height=height,width
        elseif rotation==180 then left,top,right,bottom=right,bottom,left,top
        elseif rotation==270 then left,top,right,bottom=bottom,left,top,right;width,height=height,width end
        for key,value in pairs({margin_left=left,margin_top=top,
            margin_right=right,margin_bottom=bottom,
            layout_width=width,layout_height=height}) do opts[prefix..key]=tostring(value) end
        if stream then
            opts[prefix..'crop_view']=crop_edge and '1' or '0'
        else
            local x_limit,y_limit=limit_x,limit_y
            if rotation%180==90 then x_limit,y_limit=y_limit,x_limit end
            opts[prefix..'fit_limit_x']=tostring(x_limit or 0)
            opts[prefix..'fit_limit_y']=tostring(y_limit or 0)
            opts[prefix..'source_aspect']=tostring(ratio)
            opts[prefix..'auto_view']=auto_view and '1' or '0'
            opts[prefix..'image_rotation']=tostring(rotation)
        end
    end
    -- Avoid invalidating the GPU pipeline when the next image uses the same pose.
    if utils.format_json(opts)~=before then mp.set_property_native('glsl-shader-opts',opts) end
    if stream then
        local cw,ch=canvas.w,canvas.h
        if rotation%180==90 then cw,ch=ch,cw end
        stream_pending=string.format('%.12g %.12g %.12g %.12g %d %d',x,y,sx,sy,cw,ch)
    end
    if view_path and mp.get_property('path')==view_path then
        pose_serial=pose_serial+1
        poses[view_path]={identity=view_identity,z=M.z,nx=M.nx,ny=M.ny,
            auto_view=auto_view,rotation=rotation,serial=pose_serial}
        local count,oldest=0,nil
        for path,pose in pairs(poses) do count=count+1;if not oldest or pose.serial<poses[oldest].serial then oldest=path end end
        if count>32 then poses[oldest]=nil end
    end
    if debug_info then
        mp.set_property_native('user-data/viewer/image-view',{z=M.z,x=cx,y=cy,w=w,h=h,
            left=canvas.x,top=canvas.y,width=canvas.w,height=canvas.h,rotation=rotation})
    end
end
function M.apply(z,x,y)
    if not M.active or not canvas then return end
    auto_view=false
    M.z=z;M.nx=(x-canvas.x)/canvas.w;M.ny=(y-canvas.y)/canvas.h
    publish()
end
local function align_origin()
    if not canvas or not auto_view then return end
    M.nx=.5;M.ny=.5
    if not crop_edge then return end
    local aspect=M.aspect()
    local h=math.max(canvas.h,canvas.w/aspect)
    if crop_edge=='left' then M.nx=h*aspect/(2*canvas.w)
    else M.ny=h/(2*canvas.h) end
end
function M.reset()
    auto_view=true
    M.z=0;M.nx=.5;M.ny=.5
    align_origin()
    publish()
end
function M.actual_size()
    if not M.active or not canvas then return false end
    local cx,cy,_,h=M.geometry()
    local height=rotation%180==90 and source_width or source_height
    local factor=height/h
    local x,y=canvas.x+canvas.w/2,canvas.y+canvas.h/2
    local width=height*M.aspect()
    -- Snap the source pixel grid at 100%, avoiding an arbitrary half-pixel blur.
    local nx,ny=x+(cx-x)*factor,y+(cy-y)*factor
    M.apply(M.z+math.log(factor)/math.log(2),math.floor(nx-width/2+.5)+width/2,math.floor(ny-height/2+.5)+height/2)
    return true
end
function M.zoom_limits()
    if not M.active or not canvas then return -4,6 end
    local _,_,_,height=M.geometry()
    local original=rotation%180==90 and source_width or source_height
    local actual=M.z+math.log(original/height)/math.log(2)
    local fit=M.z+math.log(math.min(canvas.h,canvas.w/M.aspect())/height)/math.log(2)
    if stream and stream.vector then
        local raster=rotation%180==90 and stream.width or stream.height
        return math.min(-4,fit),M.z+math.log(raster/height)/math.log(2)
    end
    return math.min(-4,fit),math.max(7,actual+7)
end
function M.layout(d)
    if not M.active or not d or d.w<=0 or d.h<=0 then return end
    canvas=viewport(d)
    canvas.right=d.w-canvas.x-canvas.w;canvas.bottom=d.h-canvas.y-canvas.h
    align_origin()
    -- The shader owns aspect and cropping. Let the native destination cover the
    -- canvas directly. This also leaves tiled packets uncropped and unscaled.
    publish()
end
function M.stop(preserve_display)
    M.end_motion()
    if stream_timer then stream_timer:kill();stream_timer=nil end
    if preserve_display then return end
    stream=nil;stream_pending=nil
    if not M.active then return end
    M.active=false
    local shaders={}
    for _,path in ipairs(mp.get_property_native('glsl-shaders',{}) or {}) do
        if path~=shader then shaders[#shaders+1]=path end
    end
    mp.set_property_native('glsl-shaders',shaders)
    local opts=mp.get_property_native('glsl-shader-opts',{}) or {}
    for _,key in ipairs({'center_x','center_y','span_x','span_y','source_alpha','source_aspect','fit_limit_x','fit_limit_y','auto_view','image_rotation','audit_pages','crop_view','margin_left','margin_top','margin_right','margin_bottom','layout_width','layout_height'}) do opts[prefix..key]=original_opts[prefix..key] end
    mp.set_property_native('glsl-shader-opts',opts)
    local next_stream=mp.get_property_native('user-data/viewer/image-stream',{})
    for _,key in ipairs(properties) do
        if saved[key]~=nil and not (next_stream.active and next_stream.shader~=shader and
            (key=='keepaspect' or key=='video-unscaled' or key=='video-scale-x' or key=='video-scale-y')) then
            mp.set_property(key,saved[key])
        end
    end
    canvas=nil;ratio=nil;M.z=0
    -- Fully leaving image mode releases the retained hybrid. It can be evicted
    -- while video/audio plays; a later ordinary image starts from its template.
    shader=default_shader;prefix='viewer-image-transform/'
    mp.set_property_native('user-data/viewer/image-view',{})
end
function M.start(d,params)
    -- Validate before touching retained display state. A failed early start can
    -- be retried when decoded parameters become available.
    local p=params or mp.get_property_native('video-out-params')
    if not p or not p.dw or not p.dh or p.dw<=0 or p.dh<=0 or (p.rotate or 0)%90~=0 then return false end
    if (mp.get_property('current-vo') or mp.get_property('vo'))~='gpu-next' then M.stop();return false end
    local was_active=M.active
    local previous_shader=shader
    M.stop(true)
    stream=mp.get_property_native('user-data/viewer/image-stream',{})
    if not stream.active then stream=nil end
    -- A hybrid shader can render either its cached tile image or ordinary
    -- source pixels, selected by the current GPU frame, not the load event.
    shader=stream and stream.shader or shader or default_shader
    local namespace=shader:match('([^/\\]+)%.glsl$')..'/'
    prefix=stream and namespace or (shader~=default_shader and namespace..'native_' or namespace)
    if previous_shader~=shader then
        local opts=mp.get_property_native('glsl-shader-opts',{}) or {}
        local old=previous_shader:match('([^/\\]+)%.glsl$')..'/'..(previous_shader~=default_shader and 'native_' or '')
        for _,key in ipairs({'center_x','center_y','span_x','span_y','source_aspect','fit_limit_x','fit_limit_y','auto_view','image_rotation','margin_left','margin_top','margin_right','margin_bottom','layout_width','layout_height'}) do
            if opts[old..key] then opts[namespace..'native_'..key]=opts[old..key] end
        end
        mp.set_property_native('glsl-shader-opts',opts)
    end
    -- DYNAMIC uniforms require libplacebo. Other VOs retain the native path.
    if not shader then return false end
    source_width,source_height=p.dw,p.dh
    if stream then
        source_width,source_height=stream.logical_width or stream.width,stream.logical_height or stream.height
        local last,consumer_ready
        stream_serial=0
        stream_timer=mp.add_periodic_timer(1/60,function()
            if not stream_pending then return end
            if not consumer_ready then
                -- A camera may exist before the asynchronous VO has compiled
                -- its shader. Confirm an executed upload pass, not just the
                -- glsl-shaders property, before releasing real source pages.
                for _,passes in pairs(mp.get_property_native('vo-passes',{}) or {}) do
                    if type(passes)=='table' then for _,pass in ipairs(passes) do
                        if pass.desc and pass.desc:find('Upload missing image tiles '..stream.shader_prefix,1,true) then consumer_ready=true end
                    end end
                end
                if not consumer_ready then return end
            end
            if stream_pending==last then return end
            stream_serial=stream_serial+1
            local f=io.open(stream.request..'.pending','wb')
            if f then
                f:write(tostring(stream_serial)..' '..stream_pending);f:close()
                os.remove(stream.request)
                if os.rename(stream.request..'.pending',stream.request) then last=stream_pending end
            end
        end)
    end
    ratio=source_width/source_height;rotation=(p.rotate or 0)%360
    update_screen()
    if not M.active then
        saved={};for _,key in ipairs(properties) do saved[key]=mp.get_property(key) end
        original_opts=mp.get_property_native('glsl-shader-opts',{}) or {}
    end
    if stream and not was_active then for key,value in pairs(stream.restore_geometry or {}) do saved[key]=value end end
    M.active=true;M.z=0;M.nx=.5;M.ny=.5;auto_view=true
    -- An unpaused still image otherwise reuses libplacebo's old rendered frame
    -- after uniform updates. mpv's screenshot path renders separately and hides
    -- this failure. Invalidate that cache on updates so the window also animates.
    set_property('interpolation-preserve','no')
    set_property('video-unscaled','no')
    set_property('keepaspect','no')
    set_number('video-scale-x',1)
    set_number('video-scale-y',1)
    -- Copy/save image commands need source pixels, not the viewport transform.
    -- Software video captures bypass GPU hooks. Restore the user's setting on exit.
    set_property('screenshot-sw',stream and 'no' or 'yes')
    for _,key in ipairs({'video-zoom','video-pan-x','video-pan-y','video-align-x','video-align-y'}) do set_number(key,0) end
    view_path=mp.get_property('path');view_identity=source_identity(view_path)
    local pose=poses[view_path]
    if pose and pose.identity==view_identity and pose.rotation==rotation then
        M.z,M.nx,M.ny=pose.z,pose.nx,pose.ny
        auto_view=pose.auto_view
    end
    -- Publish once: fit followed by restored zoom can present a wrong-size frame.
    M.layout(d)
    local shaders={}
    for _,path in ipairs(mp.get_property_native('glsl-shaders',{}) or {}) do
        if path~=previous_shader or path==shader then shaders[#shaders+1]=path end
    end
    local installed=false
    for _,path in ipairs(shaders) do if path==shader then installed=true end end
    if not installed then table.insert(shaders,1,shader) end
    if previous_shader~=shader or not installed then mp.set_property_native('glsl-shaders',shaders) end
    return true
end
function M.rotation_changed(p)
    if not M.active or not p then return false end
    if p.rotate==nil or p.rotate%360==rotation then return false end
    if p.rotate%90~=0 then M.stop();return true end
    rotation=p.rotate%360;update_screen();M.reset()
    M.layout(mp.get_property_native('osd-dimensions'))
    return true
end
local function display_changed()
    if M.active then
        update_screen()
        align_origin()
        publish()
    end
end
mp.observe_property('display-width','number',display_changed)
mp.observe_property('display-height','number',display_changed)
return M
