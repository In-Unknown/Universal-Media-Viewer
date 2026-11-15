-- gpu-next's native zoom rounds source crops and destination rectangles.
-- Keep those fixed and transform the original image in a resizable MAIN hook.
local M={active=false,z=0}
local shader=mp.find_config_file('shaders/viewer-image-transform.glsl')
local prefix='viewer-image-transform/'
local saved,original_opts,canvas,ratio,rotation,source_width,source_height
local motion_fps_override,motion_hz
local debug_info=mp.get_property_native('user-data/viewer/debug-info',false)
mp.observe_property('user-data/viewer/debug-info','bool',function(_,value) debug_info=value end)
local properties={'video-unscaled','video-scale-x','video-scale-y','video-zoom','video-pan-x','video-pan-y','video-align-x','video-align-y','screenshot-sw','interpolation-preserve'}
local function viewport(d)
    local function margin(side,size)
        return math.floor(size*mp.get_property_number('video-margin-ratio-'..side,0)+.5)
    end
    local x,y=margin('left',d.w),margin('top',d.h)
    return {x=x,y=y,w=math.max(1,d.w-x-margin('right',d.w)),h=math.max(1,d.h-y-margin('bottom',d.h))}
end
function M.aspect() return ratio and ((rotation%180==90) and 1/ratio or ratio) end
function M.geometry()
    if not M.active or not canvas then return end
    local aspect=M.aspect()
    local h=math.min(canvas.h,canvas.w/aspect)*2^M.z
    return canvas.x+M.nx*canvas.w,canvas.y+M.ny*canvas.h,h*aspect,h
end
function M.bounds() return canvas end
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
    for key,value in pairs({center_x=x,center_y=y,span_x=sx,span_y=sy}) do
        opts[prefix..key]=string.format('%.12g',value)
    end
    -- One property update publishes both axes and scale atomically.
    mp.set_property_native('glsl-shader-opts',opts)
    if debug_info then
        mp.set_property_native('user-data/viewer/image-view',{z=M.z,x=cx,y=cy,w=w,h=h,
            left=canvas.x,top=canvas.y,width=canvas.w,height=canvas.h,rotation=rotation})
    end
end
function M.apply(z,x,y)
    if not M.active or not canvas then return end
    M.z=z;M.nx=(x-canvas.x)/canvas.w;M.ny=(y-canvas.y)/canvas.h
    publish()
end
function M.reset()
    M.z=0;M.nx=.5;M.ny=.5;publish()
end
function M.layout(d)
    if not M.active or not d or d.w<=0 or d.h<=0 then return end
    canvas=viewport(d)
    local w,h=source_width,source_height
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
function M.stop()
    M.end_motion()
    if not M.active then return end
    M.active=false
    local shaders={}
    for _,path in ipairs(mp.get_property_native('glsl-shaders',{}) or {}) do
        if path~=shader then shaders[#shaders+1]=path end
    end
    mp.set_property_native('glsl-shaders',shaders)
    local opts=mp.get_property_native('glsl-shader-opts',{}) or {}
    for _,key in ipairs({'center_x','center_y','span_x','span_y'}) do opts[prefix..key]=original_opts[prefix..key] end
    mp.set_property_native('glsl-shader-opts',opts)
    for _,key in ipairs(properties) do if saved[key]~=nil then mp.set_property(key,saved[key]) end end
    canvas=nil;ratio=nil;M.z=0
    mp.set_property_native('user-data/viewer/image-view',{})
end
function M.start(d)
    M.stop()
    -- DYNAMIC uniforms require libplacebo. Other VOs retain the native path.
    if not shader or mp.get_property('current-vo')~='gpu-next' then return false end
    local p=mp.get_property_native('video-out-params')
    if not p or not p.dw or not p.dh or p.dh<=0 or (p.rotate or 0)%90~=0 then return false end
    source_width,source_height=p.dw,p.dh
    ratio=p.dw/p.dh;rotation=(p.rotate or 0)%360
    saved={};for _,key in ipairs(properties) do saved[key]=mp.get_property(key) end
    original_opts=mp.get_property_native('glsl-shader-opts',{}) or {}
    M.active=true;M.z=0;M.nx=.5;M.ny=.5
    -- An unpaused still image otherwise reuses libplacebo's old rendered frame
    -- after uniform updates. mpv's screenshot path renders separately and hides
    -- this failure. Invalidate that cache on updates so the window also animates.
    mp.set_property('interpolation-preserve','no')
    mp.set_property('video-unscaled','yes')
    -- Copy/save image commands need source pixels, not the viewport transform.
    -- Software video captures bypass GPU hooks. Restore the user's setting on exit.
    mp.set_property('screenshot-sw','yes')
    for _,key in ipairs({'video-zoom','video-pan-x','video-pan-y','video-align-x','video-align-y'}) do mp.set_property_number(key,0) end
    M.layout(d)
    local shaders=mp.get_property_native('glsl-shaders',{}) or {}
    table.insert(shaders,1,shader);mp.set_property_native('glsl-shaders',shaders)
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
