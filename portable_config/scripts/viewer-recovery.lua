local viewer_scene=assert(loadfile(mp.find_config_file('script-modules/viewer-scene.lua')))()
-- Preserve decodable pictures/audio, and clock actual video timestamp holes.
-- A missing frame is different from a corrupt-but-decoded frame: only the
-- former gets a dark-red placeholder. Never invent per-pixel damage confidence.
local assdraw=require 'mp.assdraw'
local health=assert(loadfile(mp.find_config_file('script-modules/viewer-health-colors.lua')))()
local overlay=mp.create_osd_overlay('ass-events');overlay.z=40
local enabled,ready,epoch=false,false,0
local installed,failed=false,false
local graph_key
local published_at=0
local label='viewer-recovery-clock'
local function has_video()
    if mp.get_property_native('user-data/viewer/image-stream',{}).active then return false end
    local t=mp.get_property_native('current-tracks/video')
    if not t then
        for _,track in ipairs(mp.get_property_native('track-list') or {}) do
            if track.type=='video' and not track.image and not track.albumart then t=track;break end
        end
    end
    return t and not t.image and not t.albumart
end
local function options(name,extra)
    local value=mp.get_property_native(name) or {}
    for k,v in pairs(extra) do
        if k=='flags' and value[k] then value[k]=value[k]..v else value[k]=v end
    end
    mp.set_property_native('file-local-options/'..name,value)
end
mp.add_hook('on_preloaded',50,function()
    if not has_video() then return end
    options('vd-lavc-o',{err_detect='ignore_err',flags='+output_corrupt'})
    options('ad-lavc-o',{err_detect='ignore_err'})
    mp.set_property_native('file-local-options/vd-lavc-show-all',true)
end)
local function remove()
    if installed then mp.commandv('vf','remove','@'..label) end
    installed=false;enabled=false;failed=false;graph_key=nil;overlay:remove();overlay.data=''
    mp.set_property_native('user-data/viewer/recovery',{})
    mp.set_property_native('user-data/viewer/recovery-state',{})
end
mp.register_event('start-file',function() epoch=epoch+1;ready=false;remove();health.data={runs={}} end)
mp.register_event('file-loaded',function() ready=true end)
mp.register_event('end-file',function() ready=false;remove() end)
local function install()
    if not ready or failed or not has_video() or mp.get_property_native('user-data/viewer/mode')~='video' then return end
    if #(health.data.gaps or {})==0 then return end
    if health.data.frames==0 then return end -- fps cannot manufacture an input frame
    local fps=mp.get_property_number('container-fps',health.data.fps or 25)
    if fps<=0 then fps=25 end
    local duration=mp.get_property_number('duration',health.data.duration or 0)
    local leading,tail=false,0
    for _,gap in ipairs(health.data.gaps or {}) do
        if gap[1]<.001 then leading=true end
        if duration>0 and gap[2]>=duration-.05 then tail=math.max(tail,gap[2]-gap[1]) end
    end
    local graph=(tail>0 and string.format('tpad=stop_mode=clone:stop_duration=%.9g,',tail) or '')..
        'fps=fps='..string.format('%.9g',fps)..':round=near:eof_action=pass'..(leading and ':start_time=0' or '')
    if graph==graph_key then return end
    local anchor=mp.get_property_number('audio-pts',mp.get_property_number('time-pos',0))
    mp.set_property_native('file-local-options/hr-seek-framedrop',false)
    mp.set_property_number('file-local-options/hr-seek-demuxer-offset',2)
    if installed then mp.commandv('vf','remove','@'..label) end
    mp.command_native({'vf','add','@'..label..':lavfi=['..graph..']'})
    local found=false
    for _,filter in ipairs(mp.get_property_native('vf') or {}) do if filter.label==label then found=true end end
    if not found then failed=true;mp.msg.warn('Unable to install gap clock');return end
    installed=true;enabled=true;graph_key=graph
    mp.set_property_native('user-data/viewer/recovery',{enabled=true,fps=fps,gap_count=#health.data.gaps})
    -- Re-prime from the actual audio clock when a scan finishes during a hole.
    mp.commandv('no-osd','seek',anchor,'absolute+exact')
end
mp.observe_property('user-data/viewer/decode-health','native',function(_,data)
    health.data=data or {runs={}};install()
end)
local function gap_at(t)
    for _,gap in ipairs(health.data.gaps or {}) do if t>=gap[1]-.0001 and t<gap[2]-.0001 then return gap end end
end
mp.register_script_message('seek-percent',function(percent,exact)
    local target=math.max(0,math.min(100,tonumber(percent) or 0))*.01*mp.get_property_number('duration',0)
    install()
    if enabled then
        local gap=gap_at(target)
        mp.set_property_number('file-local-options/hr-seek-demuxer-offset',gap and math.max(2,target-gap[1]+1) or 2)
    end
    mp.commandv('seek',target,exact=='keyframes' and 'absolute' or 'absolute+exact')
end)
local function draw()
    if not ready or mp.get_property_native('user-data/viewer/mode')~='video' then return end
    if #(health.data.runs or {})==0 then
        if overlay.data~='' then overlay:remove();overlay.data='' end
        return
    end
    local pos=mp.get_property_number('time-pos',0);local gap=gap_at(pos)
    local detail=health.describe(pos/math.max(.001,health.data.duration or mp.get_property_number('duration',0)))
    local dims=mp.get_property_native('osd-dimensions') or {}
    if not dims.w or not dims.h then return end
    local a=assdraw.ass_new();local s=math.max(.5,math.min(2,dims.h/720))
    if gap then
        a:new_event();a:pos(0,0);a:an(7);a:append('{\\bord0\\shad0\\1c&H000060&}');a:draw_start();a:rect_cw(0,0,dims.w,dims.h);a:draw_stop()
        local x,y=dims.w/2,dims.h/2-40*s
        -- Vector damaged-media glyph: frame outline with a broken diagonal.
        a:new_event();a:pos(0,0);a:an(7);a:append('{\\bord0\\shad0\\1c&HAAAAAA&}');a:draw_start()
        a:rect_cw(x-25*s,y-20*s,x+25*s,y+20*s);a:rect_ccw(x-22*s,y-17*s,x+22*s,y+17*s)
        a:move_to(x+4*s,y-16*s);a:line_to(x-6*s,y-2*s);a:line_to(x+3*s,y+2*s);a:line_to(x-5*s,y+16*s);a:line_to(x+9*s,y);a:line_to(x,y-4*s);a:line_to(x+8*s,y-16*s);a:draw_stop()
        local reason=health.data.frames==0 and '视频解码失败，未能输出任何画面' or '帧时间戳存在空洞'
        local text='此时间段画面缺失或损坏\\N没有可解码视频帧，保留可播放的音轨\\N'..string.format('%.2f–%.2f 秒：%s',gap[1],gap[2],reason)
        a:new_event();a:pos(x,y+38*s);a:an(8);a:append(string.format('{\\fnSegoe UI\\fs%g\\bord0\\shad0\\1c&HCCCCCC&}',16*s)..text)
    elseif detail~='' then
        -- Keep every picture the decoder was able to emit; a small annotation
        -- cannot hide the usable portion of a partially damaged frame.
        a:new_event();a:pos(12*s,45*s);a:an(7)
        a:append(string.format('{\\fnSegoe UI\\fs%g\\bord1\\blur2\\3c&H000000&\\1c&HDDDDFF&}',12*s))
        a:append(mp.command_native({'escape-ass','画面恢复：'..detail}))
    end
    if overlay.data~=a.text or overlay.res_x~=dims.w or overlay.res_y~=dims.h then
        overlay.res_x=dims.w;overlay.res_y=dims.h;overlay.data=a.text;overlay:update()
    end
    if mp.get_time()-published_at>=.1 then
        published_at=mp.get_time()
        mp.set_property_native('user-data/viewer/recovery-state',{active=enabled,gap=gap or false,detail=detail,time=pos})
    end
end
mp.add_periodic_timer(1/30,draw)

viewer_scene.on_target(function() draw() end)
