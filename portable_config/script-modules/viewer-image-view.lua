-- gpu-next's native zoom rounds source crops and destination rectangles.
-- Keep those fixed and transform the original image in a resizable MAIN hook.
local M={active=false,z=0}
local shader=mp.find_config_file('shaders/viewer-image-transform.glsl')
local prefix='viewer-image-transform/'
local default_shader=shader
local stream,stream_timer,stream_pending,stream_serial,texture_width,texture_height
local saved,original_opts,canvas,ratio,rotation,source_width,source_height
local source_alpha
local origin_edge
local motion_fps_override,motion_hz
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
    local aspect=M.aspect()
    if not aspect then return end
    local constrained=math.max(9/16,math.min(16/9,aspect))
    local width,height=source_width,source_height
    if rotation%180==90 then width,height=height,width end
    if aspect>16/9 then return constrained,height,.70,.80 end
    if aspect<9/16 then return constrained,width/constrained,.70,.80 end
    return aspect
end
function M.geometry()
    if not M.active or not canvas then return end
    local aspect=M.aspect()
    local crop=aspect>16/9 or aspect<9/16
    local h=(crop and math.max or math.min)(canvas.h,canvas.w/aspect)*2^M.z
    return canvas.x+M.nx*canvas.w,canvas.y+M.ny*canvas.h,h*aspect,h
end
function M.bounds() return canvas end
function M.is_stream() return stream~=nil end
function M.end_motion()
    if motion_fps_override~=nil then
        mp.set_property_number('display-fps-override',motion_fps_override)
        motion_fps_override,motion_hz=nil,nil
    end
end
function M.begin_motion()
    if motion_hz then return motion_hz end
    motion_hz=mp.get_property_number('display-fps',60)
    if not motion_hz or motion_hz<20 or motion_hz>500 then motion_hz=60 end
    motion_fps_override=mp.get_property_number('display-fps-override',0)
    -- mpv's manual-redraw limiter waits a full interval when a redraw arrives
    -- early, on top of the swapchain's vsync. Give it headroom during motion;
    -- the real display/swapchain still paces presentation. Never retain this
    -- nominal-rate override for video playback or a settled image.
    mp.set_property_number('display-fps-override',math.min(1000,math.max(240,motion_hz*4)))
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
    if not stream then opts[prefix..'source_alpha']=source_alpha end
    for key,value in pairs({center_x=x,center_y=y,span_x=sx,span_y=sy}) do
        opts[prefix..key]=string.format('%.12g',value)
    end
    if stream then
        for key,value in pairs({margin_left=canvas.x,margin_top=canvas.y,
            margin_right=canvas.right,margin_bottom=canvas.bottom,
            layout_width=canvas.w,layout_height=canvas.h}) do opts[prefix..key]=tostring(value) end
    end
    -- One property update publishes both axes and scale atomically.
    mp.set_property_native('glsl-shader-opts',opts)
    if stream then
        local cw,ch=canvas.w,canvas.h
        if rotation%180==90 then cw,ch=ch,cw end
        stream_pending=string.format('%.12g %.12g %.12g %.12g %d %d',x,y,sx,sy,cw,ch)
    end
    if debug_info then
        mp.set_property_native('user-data/viewer/image-view',{z=M.z,x=cx,y=cy,w=w,h=h,
            left=canvas.x,top=canvas.y,width=canvas.w,height=canvas.h,rotation=rotation})
    end
end
function M.apply(z,x,y)
    if not M.active or not canvas then return end
    origin_edge=nil
    M.z=z;M.nx=(x-canvas.x)/canvas.w;M.ny=(y-canvas.y)/canvas.h
    publish()
end
local function align_origin()
    if not canvas or not origin_edge then return end
    local aspect=M.aspect()
    local h=math.max(canvas.h,canvas.w/aspect)
    if origin_edge=='left' then M.nx=h*aspect/(2*canvas.w)
    else M.ny=h/(2*canvas.h) end
end
function M.reset()
    M.z=0;M.nx=.5;M.ny=.5
    local aspect=M.aspect()
    origin_edge=aspect and (aspect>16/9 and 'left' or (aspect<9/16 and 'top' or nil)) or nil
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
    return math.min(-4,fit),math.max(7,actual+7)
end
function M.layout(d)
    if not M.active or not d or d.w<=0 or d.h<=0 then return end
    canvas=viewport(d)
    canvas.right=d.w-canvas.x-canvas.w;canvas.bottom=d.h-canvas.y-canvas.h
    align_origin()
    if stream then
        -- Packet input is data, not a photo. Native crop/scale must never
        -- depend on a previous window size: MAIN would then contain a cropped
        -- packet, and replays could permanently corrupt the GPU page cache.
        publish()
        return
    end
    local w,h=texture_width or source_width,texture_height or source_height
    if rotation%180==90 then w,h=h,w end
    w=math.max(1,math.floor(w*(d.par or 1)))
    -- Native unscaled sizes are integers. A fixed scale fills the canvas without
    -- changing source display aspect/dimensions (which screenshots also use).
    -- The 1/8 px bias survives float conversion, then truncates to the exact
    -- integer canvas size in mpv's aspect.c; it is never animated.
    mp.set_property_number('video-scale-x',(canvas.w+.125)/w)
    mp.set_property_number('video-scale-y',(canvas.h+.125)/h)
    publish()
end
function M.stop(preserve_display)
    M.end_motion()
    if stream_timer then stream_timer:kill();stream_timer=nil end
    if preserve_display then return end
    stream=nil;stream_pending=nil;texture_width=nil;texture_height=nil
    if not M.active then return end
    M.active=false
    local shaders={}
    for _,path in ipairs(mp.get_property_native('glsl-shaders',{}) or {}) do
        if path~=shader then shaders[#shaders+1]=path end
    end
    mp.set_property_native('glsl-shaders',shaders)
    local opts=mp.get_property_native('glsl-shader-opts',{}) or {}
    for _,key in ipairs({'center_x','center_y','span_x','span_y','source_alpha','audit_pages','margin_left','margin_top','margin_right','margin_bottom','layout_width','layout_height'}) do opts[prefix..key]=original_opts[prefix..key] end
    mp.set_property_native('glsl-shader-opts',opts)
    local next_stream=mp.get_property_native('user-data/viewer/image-stream',{})
    for _,key in ipairs(properties) do
        if saved[key]~=nil and not (next_stream.active and next_stream.shader~=shader and
            (key=='keepaspect' or key=='video-unscaled' or key=='video-scale-x' or key=='video-scale-y')) then
            mp.set_property(key,saved[key])
        end
    end
    canvas=nil;ratio=nil;M.z=0;origin_edge=nil
    mp.set_property_native('user-data/viewer/image-view',{})
end
function M.start(d)
    M.stop()
    stream=mp.get_property_native('user-data/viewer/image-stream',{})
    if not stream.active then stream=nil end
    shader=stream and stream.shader or default_shader
    prefix=stream and (stream.shader_prefix..'/') or 'viewer-image-transform/'
    -- DYNAMIC uniforms require libplacebo. Other VOs retain the native path.
    if not shader or mp.get_property('current-vo')~='gpu-next' then return false end
    local p=mp.get_property_native('video-out-params')
    if not p or not p.dw or not p.dh or p.dh<=0 or (p.rotate or 0)%90~=0 then return false end
    source_width,source_height=p.dw,p.dh
    if stream then
        texture_width,texture_height=stream.atlas_width,stream.atlas_height
        source_width,source_height=stream.width,stream.height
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
    source_alpha=(p.alpha=='straight' or p.alpha=='premul') and '1' or '0'
    ratio=source_width/source_height;rotation=(p.rotate or 0)%360
    saved={};for _,key in ipairs(properties) do saved[key]=mp.get_property(key) end
    if stream then for key,value in pairs(stream.restore_geometry or {}) do saved[key]=value end end
    original_opts=mp.get_property_native('glsl-shader-opts',{}) or {}
    M.active=true;M.z=0;M.nx=.5;M.ny=.5
    -- An unpaused still image otherwise reuses libplacebo's old rendered frame
    -- after uniform updates. mpv's screenshot path renders separately and hides
    -- this failure. Invalidate that cache on updates so the window also animates.
    mp.set_property('interpolation-preserve','no')
    mp.set_property('video-unscaled',stream and 'no' or 'yes')
    if stream then
        mp.set_property('keepaspect','no')
        mp.set_property_number('video-scale-x',1)
        mp.set_property_number('video-scale-y',1)
    end
    -- Copy/save image commands need source pixels, not the viewport transform.
    -- Software video captures bypass GPU hooks. Restore the user's setting on exit.
    mp.set_property('screenshot-sw',stream and 'no' or 'yes')
    for _,key in ipairs({'video-zoom','video-pan-x','video-pan-y','video-align-x','video-align-y'}) do mp.set_property_number(key,0) end
    M.layout(d)
    M.reset()
    local shaders=mp.get_property_native('glsl-shaders',{}) or {}
    local installed=false
    for _,path in ipairs(shaders) do if path==shader then installed=true end end
    if not installed then table.insert(shaders,1,shader);mp.set_property_native('glsl-shaders',shaders) end
    return true
end
function M.rotation_changed(p)
    if not M.active or not p or p.rotate==nil or p.rotate%360==rotation then return false end
    if p.rotate%90~=0 then M.stop();return true end
    rotation=p.rotate%360;M.z=0;M.nx=.5;M.ny=.5
    M.layout(mp.get_property_native('osd-dimensions'))
    return true
end
return M
