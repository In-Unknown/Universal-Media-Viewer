local viewer_scene=assert(loadfile(mp.find_config_file('script-modules/viewer-scene.lua')))()
-- Small, DPI-scaled feedback above the player chrome; no native outlined OSD.
local assdraw=require 'mp.assdraw'
local viewport=assert(loadfile(mp.find_config_file('script-modules/viewer-viewport.lua')))()
local overlay=mp.create_osd_overlay('ass-events')
overlay.z=4000
local measure=mp.create_osd_overlay('ass-events')
measure.compute_bounds=true;measure.hidden=true
local measured_key,measured_bounds
local function text_bounds(value,size,d)
    local key=value..':'..size..':'..d.w..':'..d.h
    if key~=measured_key then
        measure.res_x=d.w;measure.res_y=d.h
        measure.data=string.format('{\\an7\\pos(0,0)\\fnSegoe UI\\fs%g\\bord0\\shad0\\blur0\\q2}',size)..mp.command_native({'escape-ass',value})
        measured_bounds=measure:update();measured_key=key
    end
    return measured_bounds
end
local rate_label=assert(loadfile(mp.find_config_file('script-modules/viewer-rate-label.lua')))()
local notices,serial={},0
local collapsed={}
local boost,boost_started=0,0
local notice_speed
local speed_suppressed_until,loaded_at=0,mp.get_time()
local render,timer
local function clamp(v,a,b) return math.max(a,math.min(b,v)) end
local function box(a,x,y,w,h,alpha)
    a:new_event();a:pos(x,y);a:an(7)
    a:append(string.format('{\\bord0\\shad0\\blur0\\1c&H202020&\\1a&H%02X&}',alpha))
    a:draw_start();a:round_rect_cw(0,0,w,h,h*.2,h*.2);a:draw_stop()
end
local function text(a,x,y,size,value,clip)
    a:new_event();a:pos(x,y);a:an(4)
    a:append(string.format('{\\fnSegoe UI\\fs%g\\bord0\\shad0\\blur0\\1c&HF5F5F5&\\clip(0,0,%g,%g)}',size,clip.w,clip.h))
    a:append(mp.command_native({'escape-ass',value}))
end
local function animate()
    if not timer:is_enabled() then timer:resume() end
    render()
end
local function show_toast(value,duration,id,priority)
    if not value or value=='' then return end
    serial=serial+1
    id=id or ('toast-'..serial)
    local previous=notices[id]
    notices[id]={id=id,text=value,start=previous and previous.start or mp.get_time(),
        expires=mp.get_time()+(duration or 2.2),duration=duration or 2.2,
        order=previous and previous.order or serial,priority=priority or false}
    animate()
end
local function dismiss(id)
    notices[id]=nil
    animate()
end
render=function()
    local d=mp.get_property_native('osd-dimensions') or {w=0,h=0}
    if not viewport.valid(d) then return end
    local s=clamp(mp.get_property_number('display-hidpi-scale',1),1,4)
    local a=assdraw.ass_new()
    local now=mp.get_time()
    local boost_state={active=false}
    if boost>0 and not mp.get_property_native('user-data/viewer/is-image',false) then
        local caption=string.format('%g× 倍速播放中',boost)
        local measured=text_bounds(caption,20*s,d)
        local ink_width=measured.x1-measured.x0
        local w,h=78*s+ink_width,42*s
        local x,y=(d.w-w)/2,60*s
        box(a,x,y,w,h,24)
        local cycle=(now-boost_started)/.27
        local stage=math.floor(cycle)%3
        local mix=cycle-math.floor(cycle)
        local brightness={1,.6,.25}
        local levels={}
        for i=0,2 do
            local first=brightness[(i-stage)%3+1]
            local second=brightness[(i-stage-1)%3+1]
            local alpha=math.floor((1-(first+(second-first)*mix))*230)
            levels[#levels+1]=alpha
            local tx,ty=x+(17+i*12)*s,y+h/2
            a:new_event();a:pos(0,0);a:an(7)
            a:append(string.format('{\\bord0\\shad0\\blur0\\1c&HF0F0F0&\\1a&H%02X&}',alpha))
            a:draw_start();a:move_to(tx,ty-7*s);a:line_to(tx+9*s,ty);a:line_to(tx,ty+7*s);a:line_to(tx,ty-7*s);a:draw_stop()
        end
        text(a,x+61*s-measured.x0,y+h/2,20*s,caption,d)
        boost_state={active=true,text=caption,levels=levels,x=x,y=y,w=w,h=h,padding_left=17*s,padding_right=17*s}
    end
    local visible={}
    local moving=boost>0
    for id,notice in pairs(notices) do
        if now>=notice.expires then notices[id]=nil
        else
            visible[#visible+1]=notice
            -- Hidden members of a collapsed group still need their own expiry ticks.
            if notice.duration~=math.huge or now-notice.start<.22 then moving=true end
        end
    end
    table.sort(visible,function(a,b)
        if a.priority~=b.priority then return a.priority end
        return a.order<b.order
    end)
    local counts,latest_expiry={},{}
    for _,notice in ipairs(visible) do
        local value=notice.text
        counts[value]=(counts[value] or 0)+1
        latest_expiry[value]=math.max(latest_expiry[value] or 0,notice.expires)
    end
    for value in pairs(collapsed) do if not counts[value] then collapsed[value]=nil end end
    for value,count in pairs(counts) do if count>3 then collapsed[value]=true end end
    local displayed,grouped={},{}
    for _,notice in ipairs(visible) do
        if not collapsed[notice.text] or not grouped[notice.text] then
            displayed[#displayed+1]=notice
            if collapsed[notice.text] then grouped[notice.text]=true end
        end
    end
    local states={}
    for index,notice in ipairs(displayed) do
        local caption=notice.text
        if notice.id=='playback-speed' and notice_speed then
            local function width(value)
                local bounds=text_bounds(value,20*s,d)
                return bounds.x1-bounds.x0
            end
            local audio=mp.get_property('user-data/viewer/mode')=='audio'
            local control=mp.get_property_native(audio and 'user-data/viewer/audio-layout/speed_label' or
                'user-data/viewer/control-bounds/speed') or {}
            local label=control.value==notice_speed and (control.label or control.text) or
                rate_label(notice_speed,'','×',control.text_budget,width)
            caption='播放速度 '..label
        end
        local is_collapsed=collapsed[notice.text]
        local count=is_collapsed and counts[notice.text] or 1
        local age=now-notice.start
        local expiry=is_collapsed and latest_expiry[notice.text] or notice.expires
        local phase=clamp(math.min(age/.22,(expiry-now)/.22),0,1)
        local eased=1-(1-phase)^3
        local units=0
        for c in caption:gmatch('[%z\1-\127\194-\244][\128-\191]*') do units=units+(#c>1 and 1 or .55) end
        local w,h=math.min(d.w-24*s,math.max(144,units*20+36+(is_collapsed and 58 or 0))*s),42*s
        local x,y=-w+(w+16*s)*eased,(60+(index-1)*48)*s
        box(a,x,y,w,h,18)
        text(a,x+20*s,y+h/2,20*s,caption,d)
        if is_collapsed then text(a,x+w-52*s,y+h/2,20*s,'×'..count,d) end
        states[#states+1]={active=true,id=notice.id,text=caption,x=x,y=y,w=w,h=h,
            progress=phase,persistent=expiry==math.huge,count=count}
    end
    mp.set_property_native('user-data/viewer/boost-hud',boost_state)
    mp.set_property_native('user-data/viewer/toasts',states)
    mp.set_property_native('user-data/viewer/toast',states[1] or {active=false})
    overlay.res_x=d.w;overlay.res_y=d.h;overlay.data=a.text;viewport.publish(overlay)
    if not moving then timer:kill() end
end

timer=mp.add_periodic_timer(1/30,render)
timer:kill()
-- Each notice owns its lifetime; named notices can be replaced or explicitly ended.
mp.register_script_message('toast',function(value,duration,id)
    show_toast(value,duration=='persistent' and math.huge or tonumber(duration),id)
end)
mp.register_script_message('toast-dismiss',dismiss)
local operations={}
local function start_operation(id,label,delay)
    if not id or id=='' then return end
    local old=operations[id];if old then old:kill() end
    local key='operation:'..id
    if notices[key] then
        show_toast(label,math.huge,key,true);operations[id]=nil;return
    end
    local pending
    pending=mp.add_timeout(math.max(0,tonumber(delay) or 2.5),function()
        if operations[id]~=pending then return end
        operations[id]=nil;show_toast(label,math.huge,key,true)
    end)
    operations[id]=pending
end
local function end_operation(id,message,only_visible)
    if operations[id] then operations[id]:kill();operations[id]=nil end
    local key='operation:'..id
    if only_visible and (not notices[key] or notices[key].duration~=math.huge) then return end
    if message and message~='' then
        -- Keep the existing slot: completion never leaves an empty intermediate frame.
        show_toast(message,2.2,key,true)
    else dismiss(key) end
end
mp.register_script_message('operation-start',start_operation)
mp.register_script_message('operation-end',end_operation)
local load_error_timer,previous_idle
mp.register_event('start-file',function()
    if load_error_timer then load_error_timer:kill();load_error_timer=nil end
    mp.set_property_native('user-data/viewer/load-error-visible',false)
    if previous_idle~=nil then mp.set_property_native('idle',previous_idle);previous_idle=nil end
    start_operation('media-load','正在加载媒体…')
end)
mp.register_event('file-loaded',function() end_operation('media-load','媒体加载完成',true) end)
mp.register_event('end-file',function(event)
    end_operation('media-load',event.reason=='error' and '媒体加载失败' or '媒体加载已取消',event.reason~='error')
    if event.reason=='error' then
        -- mpv otherwise advances to the next playlist entry, which makes a
        -- failed image appear to have opened a different file.
        if previous_idle==nil then previous_idle=mp.get_property_native('idle',false) end
        mp.set_property_native('idle',true)
        mp.set_property_native('user-data/viewer/load-error-visible',true)
        mp.commandv('stop')
        if load_error_timer then load_error_timer:kill() end
        load_error_timer=mp.add_timeout(6,function()
            load_error_timer=nil
            mp.set_property_native('user-data/viewer/load-error-visible',false)
        end)
    end
end)
mp.observe_property('user-data/viewer/image-stream-status','native',function(_,state)
    if state and state.phase=='error' then
        show_toast('图片加载失败：'..(state.message or '读取进程异常结束'),math.huge,'image-error',true)
    else dismiss('image-error') end
end)
mp.observe_property('user-data/viewer/boost-speed','number',function(_,value)
    value=value or 0
    if boost<=0 and value>0 then boost_started=mp.get_time() end
    if boost>0 or value>0 then speed_suppressed_until=mp.get_time()+.3 end
    boost=value;animate()
end)
for _,property in ipairs({'osd-dimensions','display-hidpi-scale','window-minimized'}) do
    mp.observe_property(property,'native',function() if next(notices) or boost>0 then render() end end)
end
mp.register_event('file-loaded',function() loaded_at=mp.get_time() end)
local properties={
    ['mute']=function(v) return v and '已静音' or '已取消静音' end,
    ['ontop']=function(v) return v and '已开启窗口置顶' or '已关闭窗口置顶' end,
    ['loop-file']=function(v) return (v==false or v=='no') and '已关闭单文件循环' or '已开启单文件循环' end,
    ['loop-playlist']=function(v) return (v==false or v=='no') and '已关闭列表循环' or '已开启列表循环' end,
    ['speed']=function(v) return string.format('播放速度 %g×',v) end,
}
-- Coalesce a burst while the boost observer catches up, then update one row.
local speed_notice_timer=mp.add_timeout(.06,function()
    if boost<=0 and mp.get_time()>speed_suppressed_until then
        notice_speed=mp.get_property_number('speed',1)
        show_toast(properties.speed(notice_speed),nil,'playback-speed')
    end
end)
speed_notice_timer:kill()
for property,format in pairs(properties) do
    local initialized,previous=false,nil
    mp.observe_property(property,'native',function(_,value)
        local changed=initialized and previous~=value
        initialized=true;previous=value
        if not changed or value==nil or mp.get_time()-loaded_at<.35 or mp.get_property_native('user-data/viewer/is-image',false) then return end
        if (property=='loop-file' or property=='loop-playlist') and mp.get_property_native('user-data/viewer/mode')=='audio' then return end
        if property=='speed' then
            -- Boost and restoring its saved speed have their own feedback.
            if not speed_notice_timer:is_enabled() then speed_notice_timer:resume() end
        else show_toast(format(value)) end
    end)
end
assert(loadfile(mp.find_config_file('script-modules/viewer-screenshot.lua')))()(show_toast)

viewer_scene.on_target(function() render() end)
