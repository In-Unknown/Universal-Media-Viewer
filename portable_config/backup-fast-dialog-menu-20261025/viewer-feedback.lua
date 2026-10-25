-- Small, DPI-scaled feedback above the player chrome; no native outlined OSD.
local assdraw=require 'mp.assdraw'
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
local toast,boost,boost_started=nil,0,0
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
local function show_toast(value)
    if not value or value=='' then return end
    toast={text=value,start=mp.get_time(),duration=2.2}
    animate()
end
render=function()
    local d=mp.get_property_native('osd-dimensions') or {w=0,h=0}
    if d.w<=0 or d.h<=0 then return end
    local s=clamp(mp.get_property_number('display-hidpi-scale',1),1,4)
    local a=assdraw.ass_new()
    local now=mp.get_time()
    local boost_state={active=false}
    if boost>0 and not mp.get_property_native('user-data/viewer/is-image',false) then
        local caption=string.format('%g× 倍速播放中',boost)
        local measured=text_bounds(caption,18*s,d)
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
        text(a,x+61*s-measured.x0,y+h/2,18*s,caption,d)
        boost_state={active=true,text=caption,levels=levels,x=x,y=y,w=w,h=h,padding_left=17*s,padding_right=17*s}
    end
    if toast and now-toast.start>=toast.duration then toast=nil end
    local toast_state={active=false}
    if toast then
        local age=now-toast.start
        local phase=clamp(math.min(age/.22,(toast.duration-age)/.22),0,1)
        local eased=1-(1-phase)^3
        local units=0
        for c in toast.text:gmatch('[%z\1-\127\194-\244][\128-\191]*') do units=units+(#c>1 and 1 or .55) end
        local w,h=math.min(d.w-24*s,math.max(144,units*18+36)*s),42*s
        local x,y=-w+(w+16*s)*eased,60*s
        box(a,x,y,w,h,18)
        text(a,x+18*s,y+h/2,18*s,toast.text,d)
        toast_state={active=true,text=toast.text,x=x,y=y,w=w,h=h,progress=phase}
    end
    mp.set_property_native('user-data/viewer/boost-hud',boost_state)
    mp.set_property_native('user-data/viewer/toast',toast_state)
    overlay.res_x=d.w;overlay.res_y=d.h;overlay.data=a.text;overlay:update()
    if not toast and boost<=0 then timer:kill() end
end
timer=mp.add_periodic_timer(1/30,render)
timer:kill()
mp.register_script_message('toast',show_toast)
mp.observe_property('user-data/viewer/boost-speed','number',function(_,value)
    value=value or 0
    if boost<=0 and value>0 then boost_started=mp.get_time();toast=nil end
    if boost>0 or value>0 then speed_suppressed_until=mp.get_time()+.3 end
    boost=value;animate()
end)
for _,property in ipairs({'osd-dimensions','display-hidpi-scale'}) do
    mp.observe_property(property,'native',function() if toast or boost>0 then render() end end)
end
mp.register_event('file-loaded',function() loaded_at=mp.get_time() end)
local properties={
    ['mute']=function(v) return v and '已静音' or '已取消静音' end,
    ['ontop']=function(v) return v and '已开启窗口置顶' or '已关闭窗口置顶' end,
    ['loop-file']=function(v) return (v==false or v=='no') and '已关闭单文件循环' or '已开启单文件循环' end,
    ['loop-playlist']=function(v) return (v==false or v=='no') and '已关闭列表循环' or '已开启列表循环' end,
    ['speed']=function(v) return string.format('播放速度 %g×',v) end,
}
for property,format in pairs(properties) do
    local initialized,previous=false,nil
    mp.observe_property(property,'native',function(_,value)
        local changed=initialized and previous~=value
        initialized=true;previous=value
        if not changed or value==nil or mp.get_time()-loaded_at<.35 or mp.get_property_native('user-data/viewer/is-image',false) then return end
        if property=='speed' then
            -- Boost and restoring its saved speed have their own feedback.
            mp.add_timeout(.06,function()
                if boost<=0 and mp.get_time()>speed_suppressed_until then show_toast(format(value)) end
            end)
        else show_toast(format(value)) end
    end)
end
local utils=require 'mp.utils'
local screenshot_pending,screenshot_temp=false,nil
mp.register_script_message('screenshot',function()
    if screenshot_pending then return end
    screenshot_pending=true
    mp.set_property_native('user-data/viewer/screenshot-state','capturing')
    local pid=mp.get_property_number('pid')
    local temp=utils.join_path(os.getenv('TEMP') or os.getenv('TMP'),string.format('mpv-capture-%d-%d.png',pid,mp.get_time()*1000000))
    screenshot_temp=temp
    local name=mp.get_property('filename/no-ext','截图'):gsub('[<>:"/\\|?*%c]','_'):sub(1,120)
    local pos=math.floor(mp.get_property_number('time-pos',0))
    name=string.format('%s_%02d-%02d-%02d.png',name,math.floor(pos/3600),math.floor(pos/60)%60,pos%60)
    -- Capture now, before the dialog, so the saved image is the clicked frame.
    mp.command_native_async({'no-osd','screenshot-to-file',temp,'video'},function(success,_,err)
        if not success then
            screenshot_pending=false;os.remove(temp);mp.set_property_native('user-data/viewer/screenshot-state','error');show_toast('截图失败');mp.msg.warn(err);return
        end
        mp.set_property_native('user-data/viewer/screenshot-state','dialog')
        mp.command_native_async({name='subprocess',playback_only=false,capture_stdout=true,capture_stderr=true,
            args={'powershell.exe','-NoProfile','-STA','-WindowStyle','Hidden','-ExecutionPolicy','Bypass','-File',
                mp.find_config_file('script-modules/save-screenshot.ps1'),'-Source',temp,'-SuggestedName',name,'-OwnerPid',tostring(pid)}},
            function(ok,result,error)
                screenshot_pending=false;screenshot_temp=nil;os.remove(temp)
                local data=ok and result and utils.parse_json(result.stdout or '')
                mp.set_property_native('user-data/viewer/screenshot-state',data and data.status or 'error')
                if data and data.status=='saved' then
                    mp.set_property_native('user-data/viewer/last-screenshot',data.path)
                    show_toast('截图已保存')
                elseif not data or data.status~='cancelled' then
                    show_toast('截图保存失败');mp.msg.warn(data and data.message or (result and result.stderr) or error)
                end
            end)
    end)
end)
mp.register_event('shutdown',function() if screenshot_temp then os.remove(screenshot_temp) end end)
