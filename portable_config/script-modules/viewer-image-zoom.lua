-- Continuous wheel trajectory, independent of the image renderer.
local M={}
local camera=assert(loadfile(mp.find_config_file('script-modules/viewer-image-view.lua')))()
local native=assert(loadfile(mp.find_config_file('script-modules/viewer-image-zoom-native.lua')))()
local view,timer
local duration=.28
local function clamp(v,a,b) return math.max(a,math.min(b,v)) end
local function stop_timer()
    if timer then timer:kill();timer=nil end
    camera.end_motion()
end
function M.cancel()
    stop_timer();view=nil;native.cancel()
end
function M.reset() M.cancel();camera.reset();return camera.active end
function M.actual_size() M.cancel();return camera.actual_size() end
function M.start(image,d,params)
    M.cancel()
    if image then return camera.start(d,params) end
    camera.stop()
end
function M.aspect() return camera.aspect() end
function M.window_fit() return camera.window_fit() end
function M.layout(d)
    local old=camera.bounds()
    if old then
        -- Layout changes redefine the canvas; retain the displayed pose, stop input.
        local w=d.w*(1-mp.get_property_number('video-margin-ratio-left',0)-mp.get_property_number('video-margin-ratio-right',0))
        local h=d.h*(1-mp.get_property_number('video-margin-ratio-top',0)-mp.get_property_number('video-margin-ratio-bottom',0))
        if math.abs(w-old.w)>.51 or math.abs(h-old.h)>.51 then M.cancel() end
    end
    camera.layout(d)
end
function M.drag_begin(d)
    M.cancel()
    if camera.active and camera.bounds() then
        local x,y,w,h=camera.geometry()
        return {x=x,y=y,w=w,h=h,z=camera.z,gpu=true}
    end
    return {x=mp.get_property_number('video-pan-x',0),y=mp.get_property_number('video-pan-y',0),
        w=math.max(1,d.w-(d.ml or 0)-(d.mr or 0)),h=math.max(1,d.h-(d.mt or 0)-(d.mb or 0))}
end
function M.drag_to(p,dx,dy)
    if p.gpu then
        local b=camera.bounds();if not b then return end
        camera.apply(p.z,clamp(p.x+dx,b.x+b.w/2-3*p.w,b.x+b.w/2+3*p.w),
            clamp(p.y+dy,b.y+b.h/2-3*p.h,b.y+b.h/2+3*p.h))
    else
        mp.set_property_number('video-pan-x',clamp(p.x+dx/p.w,-3,3))
        mp.set_property_number('video-pan-y',clamp(p.y+dy/p.h,-3,3))
    end
end
local function advance(a,now)
    while a.steps[1] and now-a.steps[1].time>=duration do
        a.base=a.base+a.steps[1].delta;table.remove(a.steps,1)
    end
    local z,velocity,acceleration=a.base,0,0
    for _,step in ipairs(a.steps) do
        local t=clamp((now-step.time)/duration,0,1)
        -- Integrating the compact velocity kernel 30*t^2*(1-t)^2 yields this
        -- quintic. Sum all active impulses, rather than replacing an animation.
        z=z+step.delta*t*t*t*(10+t*(-15+6*t))
        velocity=velocity+step.delta*30*t*t*(1-t)*(1-t)/duration
        acceleration=acceleration+step.delta*60*t*(1-t)*(1-2*t)/(duration*duration)
    end
    a.z,a.velocity,a.acceleration=z,velocity,acceleration
end
local function tick()
    local a=view;if not a or not camera.active then return end
    advance(a,mp.get_time())
    local settled=#a.steps==0
    if settled then a.z=a.target;a.base=a.target end
    local scale=2^(a.z-a.base_zoom)
    camera.apply(a.z,a.mouse_x+a.point_x*a.width*scale,a.mouse_y+a.point_y*a.height*scale)
    a.applied_zoom=a.z
    if settled then stop_timer() end
end
function M.by(amount,d,mouse)
    if not camera.active then native.by(amount,d,mouse);return end
    amount=tonumber(amount)
    if not amount or amount~=amount or amount==0 then return end
    local b=camera.bounds();if not b then return end
    local mx=clamp(mouse.hover and mouse.x or b.x+b.w/2,b.x,b.x+b.w)
    local my=clamp(mouse.hover and mouse.y or b.y+b.h/2,b.y,b.y+b.h)
    local cx,cy,w,h=camera.geometry()
    if not view then
        local z=camera.z
        view={z=z,target=z,base=z,steps={},base_zoom=z,width=w,height=h,
            mouse_x=mx,mouse_y=my,point_x=(cx-mx)/w,point_y=(cy-my)/h,applied_zoom=z}
    elseif mx~=view.mouse_x or my~=view.mouse_y then
        -- Reanchor the last submitted frame, never delayed integer OSD bounds.
        local scale=2^(view.applied_zoom-view.base_zoom)
        view.point_x=(cx-mx)/(view.width*scale);view.point_y=(cy-my)/(view.height*scale)
        view.mouse_x,view.mouse_y=mx,my
    end
    local minimum,maximum=camera.zoom_limits()
    local target=clamp(view.target+amount,minimum,maximum)
    local delta=target-view.target
    if delta==0 then return end
    view.target=target;view.steps[#view.steps+1]={time=mp.get_time(),delta=delta}
    if not timer then
        local hz=camera.begin_motion()
        -- Excess uniform submissions contend with presentation: on a 60 Hz
        -- window, 240 Hz updates produced alternating 31/4 ms camera samples.
        -- Sample at the real refresh rate; the temporary VO override only
        -- relaxes mpv's redraw limiter and must not drive this timer.
        timer=mp.add_periodic_timer(1/clamp(hz,20,500),tick)
    end
end
mp.observe_property('video-out-params','native',function(_,p)
    if camera.rotation_changed(p) then M.cancel() end
end)
-- The VO still presents the previous image during demux/preload. Keep its
-- complete presentation state until the next preloaded transaction replaces it.
local function cleanup(event) M.cancel();camera.stop(true) end
mp.register_event('start-file',cleanup)
mp.register_event('end-file',cleanup)
mp.register_event('shutdown',function() M.cancel();camera.stop(true) end)
return M
