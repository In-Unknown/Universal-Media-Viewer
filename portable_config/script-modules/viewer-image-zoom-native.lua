-- Wheel impulses overlap in one finite, C2-continuous trajectory. New input
-- never restarts motion; the last impulse finishes with zero speed/acceleration.
-- Native alignment fixes the anchor: each animation frame changes ONLY zoom.
-- Updating zoom and compensating pan separately can render mixed-frame states.
local M={}
local view,timer
local duration=.28 -- A short, bounded input delay bridges discrete wheel notches.
local function clamp(v,a,b) return math.max(a,math.min(b,v)) end
local function stop_timer()
    if timer then timer:kill();timer=nil end
end
function M.cancel()
    stop_timer();view=nil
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
    local a=view;if not a then return end
    advance(a,mp.get_time())
    local settled=#a.steps==0
    if settled then a.z=a.target;a.base=a.target end
    mp.set_property_number('video-zoom',a.z)
    a.applied_zoom=a.z
    if settled then stop_timer() end
end
local function viewport(d)
    local function margin(side,size)
        return math.floor(size*mp.get_property_number('video-margin-ratio-'..side,0)+.5)
    end
    local left,top=margin('left',d.w),margin('top',d.h)
    local w=d.w-left-margin('right',d.w)
    local h=d.h-top-margin('bottom',d.h)
    return left,top,math.max(1,w),math.max(1,h)
end
function M.by(amount,d,mouse)
    amount=tonumber(amount)
    if not amount or amount~=amount or amount==0 then return end
    local z=mp.get_property_number('video-zoom',0)
    local px=mp.get_property_number('video-pan-x',0)
    local py=mp.get_property_number('video-pan-y',0)
    local ax=mp.get_property_number('video-align-x',0)
    local ay=mp.get_property_number('video-align-y',0)
    if view and (math.abs(z-view.applied_zoom)>1e-5 or math.abs(px-view.pan_x)>1e-5
        or math.abs(py-view.pan_y)>1e-5 or math.abs(ax-view.align_x)>1e-5 or math.abs(ay-view.align_y)>1e-5) then
        M.cancel() -- Respect commands/dragging outside this controller.
    end
    local left,top,vw,vh=viewport(d)
    local mx=clamp(mouse.hover and mouse.x or left+vw/2,left,left+vw)
    local my=clamp(mouse.hover and mouse.y or top+vh/2,top,top+vh)
    local now=mp.get_time()
    local reanchor=not view or mx~=view.mouse_x or my~=view.mouse_y
    if not view then
        local w=d.w-(d.ml or 0)-(d.mr or 0)
        local h=d.h-(d.mt or 0)-(d.mb or 0)
        if w<=0 or h<=0 then return end
        local cx,cy=(d.ml or 0)+w/2,(d.mt or 0)+h/2
        view={z=z,target=z,base=z,steps={},velocity=0,acceleration=0,base_zoom=z,width=w,height=h,
            mouse_x=mx,mouse_y=my,point_x=(cx-mx)/w,point_y=(cy-my)/h,applied_zoom=z}
    else
        if reanchor then
            -- Reanchor the last submitted frame analytically. OSD bounds are
            -- rounded and lag behind animation; never feed them back per notch.
            local scale=2^(view.applied_zoom-view.base_zoom)
            view.point_x=view.point_x+(view.mouse_x-mx)/(view.width*scale)
            view.point_y=view.point_y+(view.mouse_y-my)/(view.height*scale)
            view.mouse_x,view.mouse_y=mx,my
        end
    end
    if reanchor then
        ax=2*(mx-left)/vw-1;ay=2*(my-top)/vh-1
        px=clamp(view.point_x+ax/2,-3,3);py=clamp(view.point_y+ay/2,-3,3)
        -- C = viewport_center + align*(viewport_size-image_size)/2 + pan*image_size.
        -- Choose align so its fixed term is the pointer; pan then stays constant.
        mp.command(string.format('no-osd set video-align-x %.12f; no-osd set video-align-y %.12f; no-osd set video-pan-x %.12f; no-osd set video-pan-y %.12f',ax,ay,px,py))
        view.align_x,view.align_y,view.pan_x,view.pan_y=ax,ay,px,py
        view.point_x,view.point_y=px-ax/2,py-ay/2
    end
    local target=clamp(view.target+amount,-4,6)
    local delta=target-view.target
    if delta==0 then return end
    view.target=target
    view.steps[#view.steps+1]={time=now,delta=delta}
    if not timer then
        local hz=mp.get_property_number('display-fps',60)
        timer=mp.add_periodic_timer(1/clamp(hz*2,120,480),tick)
    end
end
mp.register_event('start-file',M.cancel)
mp.register_event('end-file',M.cancel)
mp.register_event('shutdown',M.cancel)
return M
