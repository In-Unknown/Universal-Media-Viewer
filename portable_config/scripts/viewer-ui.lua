local update_icon=assert(loadfile(mp.find_config_file('script-modules/viewer-update-icon.lua')))()
local viewer_scene=assert(loadfile(mp.find_config_file('script-modules/viewer-scene.lua')))()
-- Photos-like image chrome and independently auto-hiding video chrome.
local assdraw,utils=require 'mp.assdraw',require 'mp.utils'
local native=assert(loadfile(mp.find_config_file('script-modules/viewer-native.lua')))()
local window=assert(loadfile(mp.find_config_file('script-modules/viewer-window.lua')))()(native)
local viewport=assert(loadfile(mp.find_config_file('script-modules/viewer-viewport.lua')))()
local media=assert(loadfile(mp.find_config_file('script-modules/viewer-media.lua')))()
local headers=assert(loadfile(mp.find_config_file('script-modules/viewer-metadata.lua')))()
local content=assert(loadfile(mp.find_config_file('script-modules/viewer-content.lua')))()
local video_info=assert(loadfile(mp.find_config_file('script-modules/viewer-video-info.lua')))()
local info_text=assert(loadfile(mp.find_config_file('script-modules/viewer-info-text.lua')))()
local contrast=assert(loadfile(mp.find_config_file('script-modules/viewer-contrast.lua')))()
local spectrum_layout=assert(loadfile(mp.find_config_file('script-modules/viewer-spectrum-layout.lua')))()
local style=assert(loadfile(mp.find_config_file('script-modules/viewer-style.lua')))()
local image_zoom=assert(loadfile(mp.find_config_file('script-modules/viewer-image-zoom.lua')))()
local video_sections,last_info_refresh={},0
local header_fade={}
local last_info_key,fade_key
local fade=mp.create_osd_overlay('ass-events');fade.z=1500
local ui,matte=mp.create_osd_overlay('ass-events'),mp.create_osd_overlay('ass-events')
ui.z=2000;matte.z=100 -- letterbox fill must remain BELOW ModernZ (z=1000).
local image_mode,dragging,bound,info=false,nil,false,false
local audio_mode=false
local update_state={}
local function update_available() return update_state.status=='available' end
local mouse={x=0,y=0,hover=false}
local metadata,original={},{}
local volume_anchor={}
local volume_until,chrome_until,drawer_scroll=0,0,0
local motion=assert(loadfile(mp.find_config_file('script-modules/viewer-motion.lua')))()
local scrolling=motion.new()
local last_keepalive=0
local image_index,image_total=0,0
local render,update_input,update_layout
local render_count=0
for _,p in ipairs({'cursor-autohide','window-dragging','osd-level','taskbar-progress','video-align-x','video-align-y'}) do original[p]=mp.get_property(p) end
local BG='202020'
local function clamp(v,a,b) return math.max(a,math.min(b,v)) end
-- Reading osd-dimensions synchronously waits on the video output. Wheel input
-- must use observed layout, otherwise every notch can stall animation sampling
-- for a whole vsync interval even when the window has not changed size.
local layout_dimensions=mp.get_property_native('osd-dimensions') or {w=0,h=0}
local function geometry()
    local d=layout_dimensions
    -- mpv reports 1 until VO initialization, even on a 200% desktop. Native DPI
    -- is available before the first frame and keeps preloaded chrome identical.
    local s=clamp(native.display_scale(),1,4)
    local fs=mp.get_property_native('fullscreen')
    -- Video chrome overlays the video; only image chrome reserves canvas space.
    return d,s,(image_mode and fs) and 0 or 48*s,48*s,(image_mode and not fs) and 36*s or 0
end
local function top_visible()
    return image_mode or mp.get_time()<chrome_until or (mouse.hover and mouse.y<48*select(2,geometry()))
end
local function drawer()
    if not info then return nil end
    local d,s,top,bw,bottom=geometry()
    local w=math.min(352*s,d.w*.62)
    if not image_mode then
        w=math.min(448*s,d.w*.78)
        return {x=d.w-w,y=top,w=w,h=math.max(0,d.h-top),space=0,header=48*s}
    end
    return {x=d.w-w+8*s,y=top+8*s,w=w-16*s,h=d.h-top-bottom-16*s,space=w,header=56*s}
end
local function in_box(x,y,b)
    return b and x>=b.x and x<=b.x+b.w and y>=b.y and y<=b.y+b.h
end
local function in_drawer(x,y)
    local d=drawer()
    return in_box(x,y,d)
end
local function volume_box()
    if image_mode or mp.get_time()>volume_until then return nil end
    local d,s,top=geometry()
    local a=volume_anchor
    -- A narrow window may hide the OSC volume button; retain an accessible popup.
    local cx=a.x1 and (a.x1+a.x2)/2 or 42*s
    local base=a.y1 or d.h-38*s
    local w,h=64*s,math.min(232*s,math.max(96*s,d.h-top-32*s))
    local y=math.max(top+4*s,base-h-12*s)
    return {x=clamp(cx-w/2,8*s,math.max(8*s,d.w-w-8*s)),y=y,w=w,h=h,
        track_top=y+48*s,track_bottom=y+h-22*s}
end
local function on_volume_icon()
    local a=volume_anchor
    return not image_mode and mp.get_property_native('user-data/viewer/osc-visible',false)
        and a.x1 and mouse.hover and mouse.x>=a.x1-8 and mouse.x<=a.x2+8
        and mouse.y>=a.y1-8 and mouse.y<=a.y2+8
end
local video_pan
local function reset_view()
    video_pan=nil
    if image_zoom.reset() then return end
    mp.command(string.format('no-osd set video-zoom 0; no-osd set video-pan-x 0; no-osd set video-pan-y 0; no-osd set video-align-x %g; no-osd set video-align-y %g',
        tonumber(original['video-align-x']) or 0,tonumber(original['video-align-y']) or 0))
end
local image_prepared=false
local function fit_window()
    local d,s,top,bw,bottom=geometry()
    local aspect,height,maxw,maxh
    if image_mode then aspect,height,maxw,maxh=image_zoom.window_fit() end
    window.fit_initial(image_mode,math.floor(top+bottom+.5),aspect or image_zoom.aspect(),height,maxw,maxh)
end
-- Let the VO create the first video window at its final size. The old delayed
-- native.fit() showed the source-sized window for ~80 ms before enlarging it.
-- Native autofit uses the selected stream's decoded aspect/SAR/rotation and
-- target monitor work area; no guessed dimensions or visibility timer needed.
mp.add_hook('on_preloaded',60,function()
    image_prepared=false
    local stream=mp.get_property_native('user-data/viewer/image-stream',{})
    local image_track
    for _,track in ipairs(mp.get_property_native('track-list',{})) do
        if track.type=='video' and (track.image or (track.codec=='gif' and mp.get_property('file-format')=='gif')) and not track.albumart and not track.external then image_track=track;break end
    end
    if (stream.active or image_track) and mp.get_property('options/vid')~='no' then
        local width=stream.active and stream.width or image_track['demux-w']
        local height=stream.active and stream.height or image_track['demux-h']
        if width and height and width>0 and height>0 then
            local orientation=mp.get_property_native('user-data/viewer/image-orientation',{})
            if (orientation.rotate or 0)%180==90 then width,height=height,width end
            local rotation=mp.get_property_number('video-rotate',0)%360
            local ww,hh=width,height
            if rotation%180==90 then ww,hh=height,width end
            local dimensions=native.prepare_image_window(ww,hh)
            local d=layout_dimensions
            if not d or d.w<=0 or d.h<=0 then
                local gw,gh=mp.get_property('geometry',''):match('^(%d+)x(%d+)')
                d=dimensions or (gw and {w=tonumber(gw),h=tonumber(gh),par=1}) or d
            end
            if d and d.w>0 and d.h>0 then
                info=info and image_mode
                image_mode=true;audio_mode=false;layout_dimensions=d
                image_prepared=image_zoom.start(true,d,{dw=width,dh=height,rotate=rotation})
                update_layout(true)
            end
        end
        return
    end
    image_zoom.start(false)
    if mp.get_property_native('user-data/viewer/window-fitted',false)
        or mp.get_property_native('vo-configured',false)
        or mp.get_property_native('user-data/viewer/image-stream',{}).active
        or mp.get_property('options/vid')=='no' then return end
    local moving=false
    for _,track in ipairs(mp.get_property_native('track-list',{})) do
        if track.type=='video' and not track.external and not track.albumart and not track.image then moving=true;break end
    end
    if not moving then return end
    -- Explicit geometry remains authoritative. Otherwise match the existing
    -- 88% work-area fit, including upscaling small videos, before the first show.
    if mp.get_property('geometry','')=='' then
        -- Keep this for the window lifetime. Restoring a file-local autofit at
        -- end-file resizes the still-visible window back to source dimensions.
        mp.set_property('autofit','88%x88%')
    end
    window.claim_initial_fit()
end)
local function copy_selection_or_media()
    if info_text.selected() then info_text.copy()
    else mp.commandv('script-message-to','viewer_clipboard','copy') end
end
local sync_info_keys
local function toggle_info()
    if audio_mode then mp.commandv('script-message-to','viewer_audio','toggle-info');return end
    image_zoom.cancel()
    info=not info;drawer_scroll=0;scrolling:reset(0);if scrolling.loop then scrolling.loop.stop() end
    info_text.clear()
    sync_info_keys()
    if info and not image_mode then video_sections=video_info.read();last_info_refresh=mp.get_time() end
    mp.set_property_native('user-data/viewer/info-visible',info)
    update_layout()
end
sync_info_keys=function()
    local editing=mp.get_property_native('user-data/mpv/console/open',false)
    if not editing and mp.get_property('path') then
        mp.add_forced_key_binding('i','viewer-info',toggle_info)
        mp.add_forced_key_binding('I','viewer-info-shift',toggle_info)
    else
        mp.remove_key_binding('viewer-info')
        mp.remove_key_binding('viewer-info-shift')
    end
    if info and not editing then mp.add_forced_key_binding('Ctrl+c','viewer-copy-info',copy_selection_or_media)
    else mp.remove_key_binding('viewer-copy-info') end
end
local function button_at(x,y)
    local d,s,top,bw,bottom=geometry()
    local pane=drawer()
    if image_mode and pane and x>=pane.x+pane.w-48*s and x<=pane.x+pane.w and y>=pane.y and y<pane.y+pane.header then return 5 end
    if bottom>0 and y>=d.h-bottom and x>=d.w-bw then return 4 end
    if update_available() and top_visible() and top>0 and y>=0 and y<top and x>=d.w-5*bw and x<d.w-3*bw then return 6 end
    if not top_visible() or top==0 or y>=top or y<0 or x<d.w-3*bw or x>=d.w then return nil end
    return math.min(3,math.floor((x-(d.w-3*bw))/bw)+1)
end
local function set_slider(y)
    local b=volume_box()
    if not b then return end
    local maximum=mp.get_property_number('volume-max',100)
    mp.set_property_number('volume',math.floor(clamp((b.track_bottom-y)/(b.track_bottom-b.track_top),0,1)*maximum+.5))
    mp.set_property_native('mute',false)
    volume_until=mp.get_time()+2
end
local function toggle_window_size()
    window.toggle_size()
end
local function animation_bar()
    if not image_mode or not media.animation() then return end
    local d,s,top,bw,bottom=geometry()
    local full=mp.get_property_native('fullscreen',false)
    return {x=0,y=full and 0 or math.max(0,top-12*s),w=d.w,h=12*s,s=s,edge=full and 0 or top,full=full}
end
local function animation_seek(bar,x)
    local duration=mp.get_property_number('duration',0)
    if duration>0 then mp.commandv('seek',tostring(clamp((x-bar.x)/bar.w,0,1)*math.max(0,duration-.001)),'absolute+exact') end
end
-- A first release is also the prefix of a double-click. Commit pause only
-- after mpv's own double-click interval; double-click cancels it before resize.
local pause_click_timer
local function cancel_pause_click()
    if pause_click_timer then pause_click_timer:kill();pause_click_timer=nil end
end
local function queue_pause_click()
    cancel_pause_click()
    local path=mp.get_property('path')
    local paused=mp.get_property_native('pause',false)
    local delay=math.max(0,mp.get_property_number('input-doubleclick-time',300))/1000+.02
    pause_click_timer=mp.add_timeout(delay,function()
        pause_click_timer=nil
        if mp.get_property('path')==path and mp.get_property_native('pause',false)==paused then
            mp.set_property_native('pause',not paused)
        end
    end)
end
mp.register_event('start-file',cancel_pause_click)
mp.register_event('end-file',cancel_pause_click)
mp.observe_property('focused','bool',function(_,v) if v==false then cancel_pause_click() end end)
local function on_left(e)
    -- Read the final position as well: a fast release can precede the queued
    -- mouse-pos observer notification.
    mouse=mp.get_property_native('mouse-pos') or mouse
    local d,s,top,bw,bottom=geometry()
    local bar=animation_bar()
    if dragging and dragging.timeline then
        if e.event=='up' then
            if not e.canceled and bar then animation_seek(bar,mouse.x) end
            mp.set_property_native('pause',dragging.paused);dragging=nil
        end
        update_input();render();return
    end
    if bar and mouse.y>=bar.y and mouse.y<=bar.y+bar.h and mouse.x>=bar.x and mouse.x<=bar.x+bar.w then
        if e.event=='down' then
            cancel_pause_click()
            dragging={timeline=true,paused=mp.get_property_native('pause',false)}
            mp.set_property_native('pause',true);animation_seek(bar,mouse.x)
        elseif e.event=='press' then animation_seek(bar,mouse.x) end
        update_input();render();return
    end
    if e.event=='press' and bar and not info and mouse.y>=top and mouse.y<d.h-bottom then
        queue_pause_click();return
    end
    if e.event=='up' then
        if dragging and dragging.selection then
            info_text.up(mouse.x,mouse.y)
            if not e.canceled and dragging.link and not dragging.moved and info_text.link_at(mouse.x,mouse.y)==dragging.link
                and math.abs(mouse.x-dragging.startx)<=4*s and math.abs(mouse.y-dragging.starty)<=4*s then
                info_text.clear();media.reveal(dragging.link)
            end
        elseif dragging and dragging.dismiss then
            if not in_drawer(mouse.x,mouse.y) then toggle_info() end
        elseif dragging and dragging.volume then set_slider(mouse.y)
        elseif dragging and dragging.x then
            if bar and not e.canceled and math.abs(mouse.x-dragging.x)+math.abs(mouse.y-dragging.y)<=4*s then queue_pause_click() end
            image_zoom.drag_to(dragging.pose,mouse.x-dragging.x,mouse.y-dragging.y)
        end
        if not e.canceled and dragging and dragging.button and button_at(mouse.x,mouse.y)==dragging.button then
            local b=dragging.button
            if b==1 then mp.set_property_native('window-minimized',true)
            elseif b==2 then toggle_window_size()
            elseif b==3 then mp.commandv('quit')
            elseif b==4 or b==5 then toggle_info()
            elseif b==6 then mp.commandv('script-message-to','viewer_update','install') end
        end
        dragging=nil
    elseif e.event=='down' then
        local b=button_at(mouse.x,mouse.y)
        if b then dragging={button=b}
        elseif in_box(mouse.x,mouse.y,volume_box()) then dragging={volume=true};set_slider(mouse.y)
        elseif in_drawer(mouse.x,mouse.y) then
            scrolling:reset(drawer_scroll);scrolling.loop.stop()
            info_text.down(mouse.x,mouse.y)
            dragging={selection=true,link=info_text.link_at(mouse.x,mouse.y),startx=mouse.x,starty=mouse.y}
        elseif mouse.y<top and top_visible() then dragging={title=true};window.drag()
        elseif not image_mode and info then dragging={dismiss=true}
        elseif image_mode and mouse.y<d.h-bottom and not in_drawer(mouse.x,mouse.y) then
            dragging={x=mouse.x,y=mouse.y,pose=image_zoom.drag_begin(d)}
        end
    end
    update_input();render()
end
local info_button_area=window.left_button_area('console-footer-info',on_left)
local info_close_area=window.left_button_area('console-close-info',on_left)
update_input=function()
    if audio_mode then
        info_button_area();info_close_area()
        if bound then mp.remove_key_binding('viewer-left');mp.remove_key_binding('viewer-double');bound=false end
        return
    end
    local d,s,top,bw,bottom=geometry()
    local console_open=mp.get_property_native('user-data/mpv/console/open',false)
    local menu_open=mp.get_property_native('user-data/viewer/context-menu-open',false)
    local modal=console_open or menu_open
    if image_mode and console_open and not menu_open and mp.get_property_native('user-data/mpv/console/command-input',false) then
        info_button_area(d.w-bw,d.h-bottom,bw,bottom)
        local p=drawer()
        if p then info_close_area(p.x+p.w-48*s,p.y,48*s,p.header) else info_close_area() end
    else
        info_button_area();info_close_area()
    end
    local chrome_button=button_at(mouse.x,mouse.y)
    local console_chrome=console_open and not menu_open and mouse.hover and chrome_button
        and chrome_button<=3
    local active=console_chrome or (not modal and (image_mode or info or (mouse.hover and mouse.y<top and top_visible()) or in_box(mouse.x,mouse.y,volume_box())))
    if active and not bound then
        mp.add_forced_key_binding('MBTN_LEFT','viewer-left',on_left,{complex=true})
        mp.add_forced_key_binding('MBTN_LEFT_DBL','viewer-double',function()
            cancel_pause_click();dragging=nil
            mouse=mp.get_property_native('mouse-pos') or mouse
            local dim,scale,t,buttonwidth,b=geometry()
            if mouse.y<t and top_visible() and not button_at(mouse.x,mouse.y) then toggle_window_size()
            elseif image_mode and mouse.y>=t and mouse.y<dim.h-b and not in_drawer(mouse.x,mouse.y) then
                dragging=nil;mp.commandv('no-osd','cycle','fullscreen')
            end
        end)
        bound=true
    elseif not active and bound and not dragging then
        mp.remove_key_binding('viewer-left');mp.remove_key_binding('viewer-double');bound=false
    end
    local canvas=not modal and image_mode and mouse.hover and mouse.y>=top and mouse.y<d.h-bottom and not in_drawer(mouse.x,mouse.y)
    local link=not modal and info and mouse.hover and in_drawer(mouse.x,mouse.y) and info_text.link_at(mouse.x,mouse.y)
    local bar=animation_bar()
    local timeline=bar and mouse.hover and mouse.y>=bar.y and mouse.y<=bar.y+bar.h
    native.cursor((link or timeline or (dragging and dragging.timeline)) and 'hand' or canvas and (dragging and dragging.x and 'grabbing' or 'grab') or 'arrow')
end
local function rect(a,x,y,w,h,color,alpha,r)
    if w<=0 or h<=0 then return end
    a:new_event();a:append(string.format('{\\an7\\pos(0,0)\\bord0\\shad0\\1c&H%s&\\1a&H%02X&}',color,alpha or 0))
    a:draw_start()
    if r and r>0 then
        r=math.min(r,w/2,h/2);local k=.55228475*r
        a:move_to(x+r,y);a:line_to(x+w-r,y)
        a:bezier_curve(x+w-r+k,y,x+w,y+r-k,x+w,y+r)
        a:line_to(x+w,y+h-r);a:bezier_curve(x+w,y+h-r+k,x+w-r+k,y+h,x+w-r,y+h)
        a:line_to(x+r,y+h);a:bezier_curve(x+r-k,y+h,x,y+h-r+k,x,y+h-r)
        a:line_to(x,y+r);a:bezier_curve(x,y+r-k,x+r-k,y,x+r,y)
    else a:rect_cw(x,y,x+w,y+h) end
    a:draw_stop()
end
local function label(a,x,y,size,value,align,font,maxw,color,clip)
    if not font then size=style.font(size,select(2,geometry())) end
    a:new_event()
    a:append(string.format('{\\an%d\\pos(%g,%g)\\fs%g\\fn%s\\bord0\\shad0\\1c&H%s&}',align or 5,x,y,size,font or 'Segoe UI',color or 'EEEEEE'))
    if info and not image_mode and not font then
        local p=drawer();local s=select(2,geometry())
        local opacity=p and .76*clamp((x-p.x+80*s)/(p.w+80*s),0,1)^.55 or 0
        a:append(contrast.tags(x,y,size,color or 'EEEEEE',opacity))
    end
    -- Keep the text viewport vertically clipped, but leave a horizontal gutter
    -- for the diffuse shadow at the first character of each row.
    local gutter=info and not image_mode and not font and size*.9 or 0
    if clip then a:append(string.format('{\\clip(%g,%g,%g,%g)}',clip.x-gutter,clip.y,clip.x+clip.w+gutter,clip.y+clip.h))
    elseif maxw then a:append(string.format('{\\clip(%g,%g,%g,%g)}',x-gutter,y-size,x+maxw+gutter,y+size)) end
    a:append(mp.command_native({'escape-ass',tostring(value or '')}))
end
local function glyph(a,x,y,size,value,color)
    label(a,x,y,size,value,5,'Segoe MDL2 Assets',nil,color)
end
local function control_icon(a,x,y,size,name)
    label(a,x,y,size,name,5,'modernz-icons')
end
local function chars(value)
    local out={}
    for c in tostring(value):gmatch('[%z\1-\127\194-\244][\128-\191]*') do out[#out+1]=c end
    return out
end
local function shorten(value,n)
    local c=chars(value)
    return #c>n and table.concat(c,'',1,math.max(0,n-1))..'…' or value
end
local function textwidth(value,size)
    local w=0
    for _,c in ipairs(chars(value)) do w=w+(#c>1 and 1 or (c:match('[ilI1%., :|]') and .28 or .55))*size end
    return w
end
local function wrap(value,width,size)
    local lines,line={},''
    for _,c in ipairs(chars(value)) do
        if line~='' and textwidth(line..c,size)>width then lines[#lines+1]=line;line='' end
        line=line..c
    end
    lines[#lines+1]=line
    return lines
end
local function info_icon(a,x,y,h,active)
    local r=h*.24
    rect(a,x-r,y-r,r*2,r*2,'F5F5F5',0,r)
    if not active then rect(a,x-r+math.max(1,h*.025),y-r+math.max(1,h*.025),r*2-math.max(2,h*.05),r*2-math.max(2,h*.05),BG,0,r) end
    local c=active and BG or 'F5F5F5'
    rect(a,x-h*.018,y-h*.055,h*.036,h*.20,c,0,h*.012)
    rect(a,x-h*.023,y-h*.15,h*.046,h*.046,c,0,h*.023)
end
local function dimensions_icon(a,x,y,h)
    local w=h*.286;local stroke=math.max(1,h*.02)
    for i=0,2 do
        local px=x-w*.75+i*w*.26;local py=y-w*.65+i*w*.22
        rect(a,px,py,w,w*.72,'CCCCCC',0,h*.045)
        rect(a,px+stroke,py+stroke,w-2*stroke,w*.72-2*stroke,BG,0,h*.025)
    end
end
local function draw_video_drawer(a,p,s)
    -- Only a horizontal black fade is painted: no card, border, header fill,
    -- or reserved video margin. Every point remains partially transparent.
    local d=select(1,geometry())
    local key=d.w..':'..d.h..':'..p.x..':'..s
    if fade_key~=key then
        local gradient=assdraw.ass_new();local left=p.x-80*s;local width=p.w+80*s
        for i=0,95 do
            local x1=math.floor(left+width*i/96);local x2=math.floor(left+width*(i+1)/96)
            rect(gradient,x1,0,x2-x1,d.h,'000000',math.floor(255*(1-.76*((i+.5)/96)^.55)))
        end
        fade.res_x=d.w;fade.res_y=d.h;fade.data=gradient.text;viewport.publish(fade);fade_key=key
    end
    label(a,p.x+24*s,p.y+p.header/2,25*s,'信息',4)
    if info_text.selected() then label(a,p.x+p.w-24*s,p.y+p.header/2,14*s,'Ctrl+C 复制',6,nil,nil,'CCCCCC') end
    local chart=spectrum_layout.bounds(p,s);chart.dw=d.w;chart.dh=d.h
    local clip={x=p.x+24*s,y=p.y+p.header,w=p.w-48*s,h=math.max(0,chart.content_bottom-p.y-p.header)}
    mp.set_property_native('user-data/viewer/video-spectrum',chart)
    local hovered_link=mouse.hover and info_text.link_at(mouse.x,mouse.y)
    info_text.begin(clip)
    local content_start=#a.text
    local y=clip.y+32*s-drawer_scroll
    local cellw=(clip.w-20*s)/2
    local labelsize,valuesize=16*s,18*s
    local function short(row)
        if row.key=='文件名' or row.key=='标题' or row.key=='新帧' or row.key=='重绘' or row.key=='缓存' then return false end
        if row.key:find('帧率') or row.key:find('刷新率') or row.key:find('丢帧') or row.key=='音画同步' then
            return info_text.width(row.key,labelsize)+80*s+14*s<cellw
        end
        return info_text.width(row.key,labelsize)+info_text.width(row.value,valuesize)+14*s<cellw
    end
    local function rowtext(row,x,yy,w)
        local keywidth=math.min(info_text.width(row.key,labelsize)+12*s,w-42*s)
        info_text.text(a,x,yy+1*s,labelsize,row.key,'AAAAAA',label,rect)
        local wrapped=info_text.width(row.value,valuesize)<=w-keywidth and {row.value} or wrap(row.value,w-keywidth,valuesize)
        local hovered=row.link and hovered_link==row.link
        local color=row.link and (hovered and 'FFE0B5' or 'EFC79D') or 'EEEEEE'
        for j,line in ipairs(wrapped) do info_text.text(a,x+keywidth,yy+(j-1)*23*s,valuesize,line,color,label,rect,row.link) end
        return #wrapped*23*s
    end
    for _,section in ipairs(video_sections) do
        info_text.text(a,clip.x,y,20*s,section.title,'FFFFFF',label,rect);y=y+30*s
        local i=1
        while i<=#section.rows do
            local row=section.rows[i];local nextrow=section.rows[i+1]
            if nextrow and short(row) and short(nextrow) then
                local h=rowtext(row,clip.x,y,cellw)
                h=math.max(h,rowtext(nextrow,clip.x+cellw+20*s,y,cellw))
                y=y+h+2*s;i=i+2
            else
                y=y+rowtext(row,clip.x,y,clip.w)+2*s;i=i+1
            end
        end
        y=y+13*s
    end
    local maxscroll=math.max(0,y+drawer_scroll-clip.y-clip.h)
    scrolling:limit(0,maxscroll);drawer_scroll=scrolling.value
    -- Keep the transparent boundary soft even at rest: glyph shadows extend
    -- beyond the first row. Initial content padding keeps its ink fully visible.
    style.fade_content(a,content_start,clip,true,drawer_scroll<maxscroll-.5,32*s)
    mp.set_property_native('user-data/viewer/drawer-scroll-max',maxscroll)
    local selection=info_text.value()
    local publish_key=table.concat({key,drawer_scroll,selection,last_info_refresh},':')
    if publish_key~=last_info_key then
        local state={sections=video_sections,updated=last_info_refresh,scroll=drawer_scroll,x=p.x,y=p.y,w=p.w,h=p.h,overlay=true,content_height=y+drawer_scroll-clip.y,selected=selection}
        if mp.get_property_native('user-data/viewer/debug-info',false) then state.text_runs=info_text.runs end
        mp.set_property_native('user-data/viewer/video-info',state);last_info_key=publish_key
    end
end
local function draw_drawer(a,p,s)
    local link=metadata.localfile and metadata.path or nil
    local hovered=link and mouse.hover and info_text.link_at(mouse.x,mouse.y)==link
    rect(a,p.x,p.y,p.w,p.h,'252525',0,8*s)
    rect(a,p.x,p.y,p.w,p.header,'303030',0,8*s)
    rect(a,p.x,p.y+p.header-8*s,p.w,8*s,'303030')
    label(a,p.x+24*s,p.y+p.header/2,27*s,'信息',4)
    control_icon(a,p.x+p.w-30*s,p.y+p.header/2,24*s,'window_close')
    local pad=24*s
    local clip={x=p.x+pad,y=p.y+p.header,w=p.w-2*pad,h=p.h-p.header-8*s}
    info_text.begin(clip)
    local y=clip.y+20*s-drawer_scroll
    local font=20*s
    local function lines(text,color,link)
        for _,line in ipairs(wrap(text,clip.w,font)) do
            info_text.text(a,clip.x,y,font,line,color or 'CCCCCC',label,rect,link)
            y=y+26*s
        end
    end
    local function heading(text) lines(text,'F5F5F5');y=y+2*s end
    heading('文件名');lines(metadata.name or '')
    y=y+16*s
    heading('日期和时间（修改）')
    lines(metadata.date or '未知');if metadata.time then lines(metadata.time) end
    y=y+16*s
    heading('大小信息');if metadata.dimensions and metadata.dimensions~='' then lines(metadata.dimensions) end
    local details=metadata.size or ''
    if metadata.dpi then details=details..'   '..metadata.dpi..' dpi' end
    if metadata.bits then details=details..'   '..metadata.bits..' 位' end
    lines(details)
    y=y+16*s
    heading('源和文件夹位置');lines(metadata.localfile and '此电脑' or '网络')
    lines(metadata.path or '',hovered and 'FFE0B5' or 'EFC79D',link)
    local content_height=y+drawer_scroll-clip.y+12*s
    local maxscroll=math.max(0,content_height-clip.h)
    scrolling:limit(0,maxscroll);drawer_scroll=scrolling.value
    style.scroll(a,clip,drawer_scroll,maxscroll,s)
    mp.set_property_native('user-data/viewer/drawer-scroll-max',maxscroll)
    if mp.get_property_native('user-data/viewer/debug-info',false) then
        mp.set_property_native('user-data/viewer/image-info',{text_runs=info_text.runs,clip=clip,scroll=drawer_scroll,target=scrolling.target})
    end
    if maxscroll>0 then
        local thumb=math.max(28*s,clip.h*clip.h/content_height)
        rect(a,p.x+p.w-6*s,clip.y+(clip.h-thumb)*drawer_scroll/maxscroll,3*s,thumb,'727272',0,1.5*s)
    end
end
render=function()
    if audio_mode then ui:remove();matte:remove();fade:remove();fade_key=nil;return end
    contrast.sample(info and not image_mode,render)
    local render_started=mp.get_time()
    render_count=render_count+1
    local d,s,top,bw,bottom=geometry()
    if not viewport.valid(d) then return end
    local a,m=assdraw.ass_new(),assdraw.ass_new()
    if matte.data~='' then matte:remove();matte.data='' end
    local showtop=top>0 and top_visible()
    if showtop then
        if image_mode then rect(a,0,0,d.w,top,BG)
        else
            -- Fine strips give a transparent black fade without reserving space.
            if header_fade.w~=d.w or header_fade.top~=top then
                local strips=assdraw.ass_new();local height=top*1.8
                for y=0,math.floor(height)-1 do rect(strips,0,y,d.w,1,'000000',math.floor(65+190*(y/height)^.8)) end
                header_fade={w=d.w,top=top,data=strips.text}
            end
            a:append(header_fade.data)
        end
        local hover=mouse.hover and button_at(mouse.x,mouse.y)
        if hover and hover<=3 then rect(a,d.w-(4-hover)*bw,0,bw,top,hover==3 and '2311C4' or '383838',image_mode and 0 or 80) end
        local fs=top*.44
        local title_width=update_available() and (d.w-5*bw-32*s) or (d.w-6*bw)
        local title_x=update_available() and math.max(0,(d.w-5*bw)/2) or d.w/2
        local maxchars=math.max(0,math.floor(title_width/(fs*.55)))
        if maxchars>2 then label(a,title_x,top/2,fs,shorten(mp.get_property('filename','mpv'),maxchars)) end
        if update_available() then
            if hover==6 then rect(a,d.w-5*bw,0,2*bw,top,'383838',image_mode and 0 or 80) end
            update_icon.draw(a,d.w-4*bw-16*s,top/2,20*s,'E8C98C')
            label(a,d.w-4*bw+10*s,top/2,18*s,'更新',5,nil,nil,'E8C98C')
        end
        control_icon(a,d.w-2.5*bw,top/2,24*s,'window_minimize')
        control_icon(a,d.w-1.5*bw,top/2,24*s,mp.get_property_native('window-maximized') and 'window_unmaximize' or 'window_maximize')
        control_icon(a,d.w-.5*bw,top/2,24*s,'window_close')
    end
    if bottom>0 then
        rect(a,0,d.h-bottom,d.w,bottom,BG)
        -- ASS font size includes ascenders/descenders: the visible Segoe UI
        -- glyphs occupy roughly one third of the bar at this font-box ratio.
        local y=d.h-bottom/2;local fs=bottom*.50;local x=bottom*.30
        local count=string.format('%d / %d',image_index,image_total)
        local font_size=style.font(fs,s)
        local countw=info_text.width(count,font_size)
        local countx=d.w-bw-bottom*.4
        local available=countx-countw-bottom*.4
        local parts={{value=metadata.format or ''}}
        if metadata.dimensions and metadata.dimensions~='' then parts[#parts+1]={icon='dimensions',value=metadata.dimensions} end
        parts[#parts+1]={icon='',value=metadata.size or ''}
        for i,part in ipairs(parts) do
            local advance=info_text.width(part.value,font_size)
            local width=advance+(part.icon and bottom*.80 or 0)
            if x+width>available then break end
            if i>1 then x=x+bottom*.20;rect(a,x,y-bottom*.22,math.max(1,s*.7),bottom*.44,'454545');x=x+bottom*.20 end
            if part.icon then
                if part.icon=='dimensions' then dimensions_icon(a,x+bottom*.12,y,bottom)
                else glyph(a,x+bottom*.12,y,bottom/3,part.icon,'CCCCCC') end
                x=x+bottom*.40
            end
            label(a,x,y,fs,part.value,4,nil,available-x,'CCCCCC')
            x=x+advance
        end
        label(a,countx,y,fs,count,6,nil,nil,'CCCCCC')
        if mouse.hover and button_at(mouse.x,mouse.y)==4 then rect(a,d.w-bw,d.h-bottom,bw,bottom,'383838') end
        info_icon(a,d.w-bw/2,y,bottom,info)
    end
    local pane=drawer()
    if (not pane or image_mode) and fade_key then fade:remove();fade_key=nil end
    if pane then
        if image_mode then
            rect(a,d.w-pane.space,top,pane.space,d.h-top-bottom,BG)
            draw_drawer(a,pane,s)
        else draw_video_drawer(a,pane,s) end
    end
    local v=volume_box()
    if v then
        rect(a,v.x-1*s,v.y-1*s,v.w+2*s,v.h+2*s,'626262',40,12*s)
        rect(a,v.x,v.y,v.w,v.h,'202622',18,11*s)
        local volume=mp.get_property_number('volume',0)
        label(a,v.x+v.w/2,v.y+25*s,21*s,string.format('%d%%',volume+.5))
        local cx=v.x+v.w/2;local track=v.track_bottom-v.track_top
        local fraction=clamp(volume/mp.get_property_number('volume-max',100),0,1)
        local vy=v.track_bottom-track*fraction
        rect(a,cx-4*s,v.track_top,8*s,track,'626862',0,4*s)
        rect(a,cx-4*s,vy,8*s,v.track_bottom-vy,'97CE48',0,4*s)
        rect(a,cx-6.5*s,vy-6.5*s,13*s,13*s,'FFFFFF',0,6.5*s)
    end
    local bar=animation_bar()
    if bar then
        local hover=(mouse.hover and mouse.x>=0 and mouse.x<=bar.w and mouse.y>=bar.y and mouse.y<=bar.y+bar.h) or (dragging and dragging.timeline) or false
        local duration=mp.get_property_number('duration',0)
        local fraction=duration>0 and clamp(mp.get_property_number('time-pos',0)/duration,0,1) or 0
        local thickness=(hover and 4 or 2)*bar.s
        -- In fullscreen, leave enough inset for the hovered thumb to remain
        -- whole while sharing the track's centerline.
        local y=bar.full and (hover and 5*bar.s-thickness/2 or 0) or bar.edge-thickness
        rect(a,0,y,bar.w,thickness,'666666')
        rect(a,0,y,bar.w*fraction,thickness,'97CE48')
        if hover then
            local radius=5*bar.s
            local x=clamp(bar.w*fraction,radius,bar.w-radius)
            local cy=y+thickness/2
            rect(a,x-radius,cy-radius,2*radius,2*radius,'97CE48',0,radius)
        end
        bar.hover=hover;bar.fraction=fraction
        mp.set_property_native('user-data/viewer/animation-controls',bar)
    else mp.set_property_native('user-data/viewer/animation-controls',nil) end
    mp.set_property_native('user-data/viewer/volume-popup',v or {})
    mp.set_property_native('user-data/viewer/top-visible',showtop)
    if ui.data~=a.text or ui.res_x~=d.w or ui.res_y~=d.h then
        ui.res_x=d.w;ui.res_y=d.h;ui.data=a.text;viewport.publish(ui)
    end
    if mp.get_property_native('user-data/viewer/debug-info',false) then
        mp.set_property_native('user-data/viewer/render-ms',(mp.get_time()-render_started)*1000)
        mp.set_property_native('user-data/viewer/render-count',render_count)
        mp.set_property_native('user-data/viewer/pointer',{x=mouse.x,y=mouse.y})
    end
    viewer_scene.root_ready()
end
scrolling.loop=motion.loop(function(now)
    if not info or audio_mode then return false end
    if scrolling:update(now) then drawer_scroll=scrolling.value;render();update_input() end
    return scrolling:moving()
end)
local last_canvas_width,last_canvas_height
update_layout=function(preparing)
    if preparing~=true and not viewport.valid(layout_dimensions) then return end
    if mp.get_property_native('window-maximized') and not mp.get_property_native('fullscreen') then native.fill_maximized_workarea() end
    local d,s,top,bw,bottom=geometry();local p=drawer()
    if d.w~=last_canvas_width or d.h~=last_canvas_height then
        image_zoom.cancel();last_canvas_width=d.w;last_canvas_height=d.h
    end
    if d.h>0 and d.w>0 then
        for key,v in pairs({
            ['video-margin-ratio-top']=image_mode and math.min(.4,top/d.h) or 0,
            ['video-margin-ratio-bottom']=math.min(.3,bottom/d.h),
            ['video-margin-ratio-left']=0,['video-margin-ratio-right']=(image_mode and p) and p.space/d.w or 0,
        }) do if math.abs(mp.get_property_number(key,0)-v)>.000001 then mp.set_property_number(key,v) end end
        image_zoom.layout(d)
    end
    update_input()
    -- Geometry and camera uniforms must precede the first decoded frame. ASS
    -- construction need not hold the preload hook (and GPU initialization).
    -- Render from current state on the next script turn, never a captured pose.
    if preparing==true then mp.add_timeout(0,function() render() end) else render() end
end
mp.register_script_message('zoom',function(amount)
    if not image_mode then return end
    mouse=mp.get_property_native('mouse-pos') or mouse
    local d,s,top,bw,bottom=geometry()
    if in_drawer(mouse.x,mouse.y) then
        local maximum=mp.get_property_number('user-data/viewer/drawer-scroll-max',0)
        scrolling:limit(0,maximum);scrolling:by(-(tonumber(amount) or 0)*300*s);scrolling.loop.wake();return
    end
    if mouse.hover and (mouse.y<top or mouse.y>=d.h-bottom) then return end
    image_zoom.by(amount,d,mouse)
end)
mp.register_script_message('zoom-center',function(amount)
    if image_mode then image_zoom.by(amount,select(1,geometry()),{hover=false}) end
end)
mp.register_script_message('actual-size',function()
    if image_mode then image_zoom.actual_size() end
end)
mp.register_script_message('volume',function(amount)
    mouse=mp.get_property_native('mouse-pos') or mouse
    if audio_mode then mp.commandv('script-message-to','viewer_audio','wheel',amount);return end
    if image_mode then return end
    if in_drawer(mouse.x,mouse.y) then
        local graph=mp.get_property_native('user-data/viewer/video-spectrum')
        if graph and in_box(mouse.x,mouse.y,graph) then mp.commandv('script-message-to','viewer_video_spectrum','wheel',amount);return end
        local s=select(2,geometry())
        scrolling:limit(0,mp.get_property_number('user-data/viewer/drawer-scroll-max',0))
        scrolling:by(-(tonumber(amount) or 0)*12*s);scrolling.loop.wake();return
    end
    mp.set_property_number('volume',clamp(mp.get_property_number('volume',0)+(tonumber(amount) or 0),0,mp.get_property_number('volume-max',100)))
    volume_until=mp.get_time()+1.8
    mp.commandv('script-message-to','modernz','osc-show');update_input();render()
end)
mp.register_script_message('escape',function()
    if mp.get_property_native('user-data/viewer/context-menu-open',false) then mp.commandv('script-message-to','viewer_menu','close')
    elseif audio_mode then mp.commandv('script-message-to','viewer_audio','escape')
    elseif info then toggle_info()
    elseif volume_until>0 then volume_until=0;render()
    elseif mp.get_property_native('fullscreen') then mp.set_property_native('fullscreen',false)
    else mp.commandv('quit') end
end)
mp.register_script_message('toggle-info',toggle_info)
mp.register_script_message('toggle-window-size',toggle_window_size)
local function video_canvas_pointer()
    local p=mp.get_property_native('mouse-pos')
    if not p or not p.hover or image_mode or audio_mode
        or mp.get_property_native('user-data/mpv/console/open',false)
        or mp.get_property_native('user-data/viewer/context-menu-open',false) then return end
    local d,_,top=geometry()
    if not viewport.valid(d) or p.y<top or in_drawer(p.x,p.y) or in_box(p.x,p.y,volume_box()) then return end
    if mp.get_property_native('user-data/viewer/osc-visible',false) then
        local controls=mp.get_property_native('user-data/viewer/control-bounds') or {}
        for _,b in pairs(controls) do
            if p.x>=b.x1 and p.x<=b.x2 and p.y>=b.y1 and p.y<=b.y2 then return end
        end
    end
    return p,d
end

local function video_wheel(e)
    local step=tonumber(e.arg)
    if not step or e.event=='up' or video_pan then return end
    local p,d=video_canvas_pointer()
    if p then image_zoom.by(step*(e.scale or 1),d,p) end
end
local function move_video_pan(p)
    if video_pan and p and p.hover then
        image_zoom.drag_to(video_pan.pose,p.x-video_pan.x,p.y-video_pan.y)
    else
        video_pan=nil
    end
end
local function video_middle(e)
    if e.event=='up' then
        if not e.canceled then move_video_pan(mp.get_property_native('mouse-pos')) end
        video_pan=nil
    elseif e.event=='down' then
        local p,d=video_canvas_pointer()
        if p then video_pan={x=p.x,y=p.y,pose=image_zoom.drag_begin(d)} end
    end
end
mp.add_key_binding(nil,'video-wheel-zoom',video_wheel,{complex=true,scalable=true})
mp.add_key_binding(nil,'video-middle-pan',video_middle,{complex=true})

mp.register_script_message('file-mode',function(mode)
    video_pan=nil
    local keep_info=info and image_mode and mode=='image'
    audio_mode=mode=='audio'
    scrolling:reset(0);scrolling.loop.stop()
    image_mode=mode=='image';dragging=nil;info=keep_info;drawer_scroll=0;volume_until=0;chrome_until=mp.get_time()+2
    info_text.clear()
    -- Image initialization owns its per-source camera, including cached poses.
    -- A late mode notification must not reset a prepared revisit to fit.
    if not image_mode then reset_view() end
    mp.set_property_native('user-data/viewer/info-visible',info)
    -- Native whole-window dragging races Lua hit-testing, especially above OSC.
    -- The custom title bar delegates caption dragging to the Windows thread.
    mp.set_property('window-dragging','no')
    mp.set_property('osd-level',image_mode and '0' or original['osd-level'])
    mp.set_property('taskbar-progress',image_mode and 'no' or original['taskbar-progress'])
    mp.set_property('cursor-autohide',(image_mode or audio_mode) and 'no' or original['cursor-autohide'])
    if audio_mode then native.cursor('arrow') end
    local path=mp.get_property('path','')
    if not path:match('^%a[%w+.-]*://') and not path:match('^%a:[/\\]') and not path:match('^[/\\]') then path=utils.join_path(mp.get_property('working-directory',''),path) end
    local file=utils.file_info(path)
    local bytes=file and file.size or mp.get_property_number('file-size',0)
    local size=bytes>=1048576 and string.format('%.1f MB',bytes/1048576)
        or (bytes>=1024 and string.format('%.1f KB',bytes/1024) or tostring(bytes)..' B')
    metadata=image_mode and headers.read(path) or {}
    local video=mp.get_property_native('current-tracks/video') or {}
    metadata.format=content.label(path,mp.get_property('file-format',''),video.codec)
    local stream=mp.get_property_native('user-data/viewer/image-stream',{})
    if stream.vector then
        -- Tile-grid dimensions are only an address space, never image pixels.
        metadata.width=nil;metadata.height=nil
        metadata.dimensions=(stream.display_width or 0)>0 and (stream.display_height or 0)>0
            and stream.display_unit~='' and string.format('%g x %g %s',stream.display_width,stream.display_height,stream.display_unit) or ''
    else
        metadata.width=stream.active and stream.width or metadata.width or mp.get_property_number('width',0)
        metadata.height=stream.active and stream.height or metadata.height or mp.get_property_number('height',0)
        metadata.dimensions=string.format('%d x %d',metadata.width,metadata.height)
    end
    metadata.size=size;metadata.name=mp.get_property('filename','');metadata.path=path;metadata.localfile=file~=nil
    if file and file.mtime then metadata.date=os.date('%Y年%m月%d日',file.mtime);metadata.time=os.date('%H:%M',file.mtime) end
    sync_info_keys()
    mp.set_property_native('user-data/viewer/metadata',metadata)
    image_index,image_total=media.image_position()
    mp.set_property_native('user-data/viewer/image-position',{index=image_index,total=image_total})
    update_layout()
    if not image_prepared then image_zoom.start(image_mode,select(1,geometry())) end
    if not audio_mode and not mp.get_property_native('user-data/viewer/window-fitted',false) then mp.add_timeout(.08,fit_window) end
end)
mp.observe_property('mouse-pos','native',function(_,p)
    if not p then return end
    if p.x~=mouse.x or p.y~=mouse.y then chrome_until=mp.get_time()+2 end
    mouse=p
    if video_pan then move_video_pan(p) end
    if dragging and dragging.selection then
        local s=select(2,geometry())
        if math.abs(p.x-dragging.startx)>4*s or math.abs(p.y-dragging.starty)>4*s then dragging.moved=true end
        info_text.move(p.x,p.y)
    elseif dragging and dragging.timeline then
        local bar=animation_bar();if bar then animation_seek(bar,p.x) end
    elseif dragging and dragging.x then
        image_zoom.drag_to(dragging.pose,p.x-dragging.x,p.y-dragging.y)
    elseif dragging and dragging.volume then set_slider(p.y) end
    if not p.hover and not (dragging and dragging.timeline) then dragging=nil end
    if on_volume_icon() or in_box(p.x,p.y,volume_box()) then volume_until=mp.get_time()+1.2 end
    update_input();render()
end)
mp.observe_property('user-data/viewer/volume-anchor','native',function(_,v) volume_anchor=v or {};render() end)
for _,p in ipairs({'volume','mute'}) do mp.observe_property(p,'native',function()
    if not image_mode and volume_until>0 then render() end
end) end
local observed_width,observed_height
mp.observe_property('osd-dimensions','native',function(_,d)
    if not viewport.valid(d) then return end
    layout_dimensions=d
    local resized=d.w~=observed_width or d.h~=observed_height
    observed_width,observed_height=d.w,d.h
    -- Zoom only changes image bounds. Static image chrome needs no rebuilding;
    -- actual window/DPI changes and explicit drawer/mode updates still lay out.
    if image_mode and not resized then return end
    update_layout()
end)
-- file-loaded may arrive before the first decoded frame creates the VO.
mp.register_event('video-reconfig',function()
    if image_mode and not image_zoom.aspect() then
        image_zoom.start(true,select(1,geometry()))
        if image_zoom.aspect() then mp.add_timeout(.08,fit_window) end
    end
end)
mp.observe_property('display-hidpi-scale','native',update_layout)
for _,p in ipairs({'fullscreen','window-maximized','window-minimized'}) do mp.observe_property(p,'native',function()
    local d=viewport.read();if d then layout_dimensions=d;update_layout() end
end) end
local function update_position()
    if mp.get_property_native('user-data/viewer/playlist-rebuilding',false) then return end
    image_index,image_total=media.image_position()
    mp.set_property_native('user-data/viewer/image-position',{index=image_index,total=image_total})
    if image_mode then render() end
end
mp.observe_property('playlist','native',update_position)
mp.observe_property('user-data/viewer/playlist-rebuilding','bool',function(_,v) if not v then update_position() end end)
mp.observe_property('filename','native',render)
mp.observe_property('user-data/mpv/console/open','native',function(_,visible)
    if visible then volume_until=0;dragging=nil;video_pan=nil end
    sync_info_keys()
    update_input();render()
end)
mp.observe_property('user-data/mpv/console/command-input','bool',update_input)
mp.observe_property('user-data/viewer/context-menu-open','bool',function(_,visible)
    if visible then volume_until=0;dragging=nil;video_pan=nil;image_zoom.cancel() end
    update_input();render()
end)
mp.add_periodic_timer(1/30,function() if info and not image_mode and not audio_mode and contrast.moving() then render() end end)
local last_top,last_vol
mp.add_periodic_timer(.1,function()
    if image_mode or audio_mode then return end
    local now=mp.get_time()
    local hovering=mouse.hover and (on_volume_icon() or in_box(mouse.x,mouse.y,volume_box()))
    if hovering or (dragging and dragging.volume) then
        volume_until=now+1.2
        if now-last_keepalive>.5 then mp.commandv('script-message-to','modernz','osc-show');last_keepalive=now end
    end
    local top,vol=top_visible(),now<volume_until
    if top~=last_top or vol~=last_vol then last_top=top;last_vol=vol;update_input();render() end
end)
mp.register_event('shutdown',native.restore)
mp.add_key_binding(nil,'reset-image',reset_view)

-- Ordinary bindings leave OSC/menu/volume forced bindings in charge of their
-- own regions. Pause is deferred to distinguish a single from a double click.
local press_position
local function cancel_pause()
    press_position=nil;video_pan=nil;cancel_pause_click()
end
mp.add_key_binding('MBTN_LEFT','video-canvas-click',function(e)
    if image_mode or audio_mode or mp.get_property_native('user-data/mpv/console/open',false) or mp.get_property_native('user-data/viewer/context-menu-open',false) then return end
    local p=mp.get_property_native('mouse-pos') or mouse
    local _,_,top=geometry()
    -- Region routing uses this event's position, not a delayed hover binding.
    if (p.y<top and top_visible()) or (dragging and (dragging.title or dragging.button)) then
        on_left(e);return
    end
    if e.event=='down' then press_position={x=p.x,y=p.y}
    elseif e.event=='up' then
        local start=press_position;press_position=nil
        if not start or e.canceled or math.abs(start.x-p.x)+math.abs(start.y-p.y)>6*select(2,geometry()) then return end
        if info then toggle_info() else queue_pause_click() end
    end
end,{complex=true})
mp.add_key_binding('MBTN_LEFT_DBL','video-canvas-double',function()
    cancel_pause()
    if image_mode or audio_mode or info or mp.get_property_native('user-data/mpv/console/open',false)
        or mp.get_property_native('user-data/viewer/context-menu-open',false) then return end
    local p=mp.get_property_native('mouse-pos') or mouse
    local _,_,top=geometry()
    if p.y<top and top_visible() then return end
    mp.commandv('no-osd','cycle','fullscreen')
end)
mp.register_event('end-file',cancel_pause)
mp.observe_property('focused','bool',function(_,focused) if focused==false then cancel_pause();press_position=nil end end)

mp.add_periodic_timer(.1,function() if image_mode and media.animation() then render() end end)

mp.observe_property('focused','bool',function(_,focused)
    if focused==false and dragging and dragging.timeline then
        mp.set_property_native('pause',dragging.paused);dragging=nil;render()
    end
end)

viewer_scene.on_target(function(d) layout_dimensions=d;update_layout();render() end)

mp.observe_property('user-data/viewer/update','native',function(_,v) update_state=v or {};render() end)
