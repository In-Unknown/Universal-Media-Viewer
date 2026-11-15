-- Test-only deterministic clock. The real controller and GPU render each pose;
-- screenshots are taken by image-zoom-render.py after the GPU has submitted it.
local real_time,real_timer=mp.get_time,mp.add_periodic_timer
local time,timer=0
mp.get_time=function() return time end
mp.add_periodic_timer=function(_,fn)
    timer={active=true,fn=fn}
    function timer:kill() self.active=false end
    return timer
end
local zoom=assert(loadfile(mp.find_config_file('script-modules/viewer-image-zoom.lua')))()
local native=assert(loadfile(mp.find_config_file('script-modules/viewer-image-zoom-native.lua')))()
local controller=zoom
mp.register_script_message('init',function(backend)
    zoom.start(false);native.cancel();time=0
    mp.set_property_number('video-zoom',0)
    for _,p in ipairs({'video-pan-x','video-pan-y','video-align-x','video-align-y'}) do mp.set_property_number(p,0) end
    mp.set_property_number('video-margin-ratio-top',96/900)
    mp.set_property_number('video-margin-ratio-bottom',72/900)
    mp.set_property_native('user-data/viewer/debug-info',true)
    controller=backend=='native' and native or zoom
    if controller==zoom then zoom.start(true,mp.get_property_native('osd-dimensions')) end
    -- Inspect actual GPU pixels, not the software source captures used for copy.
    mp.set_property('screenshot-sw','no')
end)
mp.register_script_message('wheel',function(amount,x,y)
    controller.by(tonumber(amount),mp.get_property_native('osd-dimensions'),{x=tonumber(x),y=tonumber(y),hover=true})
end)
mp.register_script_message('step',function(value)
    time=tonumber(value)
    if timer and timer.active then timer.fn() end
end)
mp.register_script_message('drag',function(dx,dy)
    local pose=zoom.drag_begin(mp.get_property_native('osd-dimensions'))
    zoom.drag_to(pose,tonumber(dx),tonumber(dy))
end)
