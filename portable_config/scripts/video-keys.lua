-- Video-only tap seeking and hold-to-boost. Image arrow navigation is separate.
local ffi=require 'ffi'
ffi.cdef[[short __stdcall GetAsyncKeyState(int);]]
local user32=ffi.load('user32')
local enabled=false
local held,left_held,threshold=nil,false,nil
local function right_down() return user32.GetAsyncKeyState(0x27)<0 end
local function show_progress() mp.commandv('script-message-to','modernz','osc-show') end
local function seek(seconds)
    if not enabled then return end
    mp.commandv('no-osd','seek',seconds,'relative+exact')
    show_progress()
end
local function end_hold(tap)
    if threshold then threshold:kill();threshold=nil end
    local previous=held;held=nil
    mp.remove_key_binding('boost-up');mp.remove_key_binding('boost-down')
    mp.set_property_number('user-data/viewer/boost-speed',0)
    if not previous then return end
    if previous.active then
        mp.set_property_number('speed',previous.speed)
        mp.set_property_native('pause',previous.paused)
        show_progress()
    elseif tap then seek(5) end
end
local function begin_boost()
    if not held or not enabled then return end
    if threshold then threshold:kill();threshold=nil end
    held.active=true
    mp.set_property_number('speed',held.rate)
    mp.set_property_native('pause',false)
    mp.set_property_number('user-data/viewer/boost-speed',held.rate)
    show_progress()
end
local function adjust(delta)
    if not held then return end
    held.rate=math.max(1,math.min(8,held.rate+delta))
    begin_boost()
end
local function on_right(e)
    if not enabled or mp.get_property_native('user-data/mpv/console/open',false) or mp.get_property_native('user-data/viewer/context-menu-open',false) then return end
    if e.event=='press' then seek(5)
    elseif e.event=='down' and not held then
        held={speed=mp.get_property_number('speed',1),paused=mp.get_property_native('pause',false),
            rate=3,active=false,physical=right_down()}
        mp.add_forced_key_binding('UP','boost-up',function() adjust(.5) end,{repeatable=true})
        mp.add_forced_key_binding('DOWN','boost-down',function() adjust(-.5) end,{repeatable=true})
        threshold=mp.add_timeout(.35,begin_boost)
    elseif e.event=='up' and held then
        -- mpv may end a complex binding when a second key is pressed. Keep the
        -- boost while the actual RIGHT key is still held; poll its real release.
        if held.physical and right_down() then return end
        end_hold(not e.canceled)
    end
end
local function on_left(e)
    if mp.get_property_native('user-data/mpv/console/open',false) or mp.get_property_native('user-data/viewer/context-menu-open',false) then return end
    if e.event=='up' then left_held=false
    elseif e.event=='down' or e.event=='repeat' or e.event=='press' then
        left_held=e.event~='press';seek(-5)
    end
end
local function cancel()
    left_held=false;end_hold(false)
end
mp.register_script_message('cancel-hold',cancel)
mp.observe_property('user-data/mpv/console/open','bool',function(_,open) if open then cancel() end end)
mp.observe_property('user-data/viewer/mode','native',function(_,mode)
    cancel()
    enabled=mode=='video'
    if enabled then
        mp.add_key_binding('SPACE','video-pause',function()
            if not mp.get_property_native('user-data/mpv/console/open',false)
                and not mp.get_property_native('user-data/viewer/context-menu-open',false) then
                mp.commandv('no-osd','cycle','pause')
            end
        end)
        mp.add_forced_key_binding('RIGHT','video-right',on_right,{complex=true,repeatable=true})
        mp.add_forced_key_binding('LEFT','video-left',on_left,{complex=true,repeatable=true})
    else
        mp.remove_key_binding('video-pause');mp.remove_key_binding('video-right');mp.remove_key_binding('video-left')
    end
end)
mp.observe_property('focused','bool',function(_,focused) if focused==false then cancel() end end)
mp.register_event('end-file',cancel)
mp.register_event('shutdown',cancel)
local last_show=0
mp.add_periodic_timer(.04,function()
    if held and held.physical and not right_down() then end_hold(true) end
    if (held and held.active) or left_held then
        if mp.get_time()-last_show>.25 then show_progress();last_show=mp.get_time() end
    end
end)
