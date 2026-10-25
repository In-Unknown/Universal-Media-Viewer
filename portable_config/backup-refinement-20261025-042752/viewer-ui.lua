-- Local Photos-inspired chrome and image controls. No external processes.
local assdraw = require 'mp.assdraw'
local ui = mp.create_osd_overlay('ass-events')
ui.z = 2000
local image_mode, dragging, bound = false, nil, false
local mouse = {x=0, y=0, hover=false}
local original_cursor = mp.get_property('cursor-autohide', '1000')
local original_drag = mp.get_property('window-dragging', 'yes')
local original_osd = mp.get_property('osd-level', '1')
local original_taskbar = mp.get_property('taskbar-progress', 'yes')
local cursor_hidden = false
local render, update_input

local function geometry()
    local d = mp.get_property_native('osd-dimensions') or {w=0,h=0}
    local scale = mp.get_property_number('display-hidpi-scale', 1)
    scale = math.max(1, math.min(3, scale))
    local top = mp.get_property_native('fullscreen') and 0 or 44*scale
    return d, scale, top, 46*scale
end

local function clamp(v, a, b) return math.max(a, math.min(b, v)) end
local function reset_view()
    for _, name in ipairs({'video-zoom','video-pan-x','video-pan-y'}) do
        mp.set_property_number(name, 0)
    end
end

local function button_at(x,y)
    local d, s, top, bw = geometry()
    if top == 0 or y >= top or y < 0 or x < d.w-3*bw then return nil end
    return math.min(3, math.floor((x-(d.w-3*bw))/bw)+1)
end

local function left_button(e)
    local d, s, top = geometry()
    if e.event == 'up' then
        if dragging and dragging.button and button_at(mouse.x,mouse.y)==dragging.button then
            if dragging.button==1 then mp.set_property_native('window-minimized',true)
            elseif dragging.button==2 then mp.commandv('cycle','window-maximized')
            else mp.commandv('quit') end
        end
        dragging=nil
    elseif e.event == 'down' then
        if mouse.y < top then
            local b=button_at(mouse.x,mouse.y)
            if b then dragging={button=b}
            else mp.commandv('begin-vo-dragging') end
        elseif image_mode then
            dragging={x=mouse.x,y=mouse.y,
                panx=mp.get_property_number('video-pan-x',0),
                pany=mp.get_property_number('video-pan-y',0),
                w=math.max(1,d.w-(d.ml or 0)-(d.mr or 0)),
                h=math.max(1,d.h-(d.mt or 0)-(d.mb or 0))}
        end
    end
    render()
end

update_input = function()
    local d,s,top=geometry()
    local active=image_mode or (mouse.hover and mouse.y<top)
    if active and not bound then
        mp.add_forced_key_binding('MBTN_LEFT','viewer-left',left_button,{complex=true})
        mp.add_forced_key_binding('MBTN_LEFT_DBL','viewer-double',function()
            if mouse.y< select(3,geometry()) and not button_at(mouse.x,mouse.y) then
                mp.commandv('cycle','window-maximized')
            elseif image_mode and mouse.y>=select(3,geometry()) then reset_view() end
        end)
        bound=true
    elseif not active and bound and not dragging then
        mp.remove_key_binding('viewer-left')
        mp.remove_key_binding('viewer-double')
        bound=false
    end
    local hide=image_mode and mouse.hover and mouse.y>=top
    if hide~=cursor_hidden then
        cursor_hidden=hide
        mp.set_property('cursor-autohide',hide and 'always' or (image_mode and 'no' or original_cursor))
    end
end

local function rect(a,x,y,w,h,color)
    a:new_event()
    a:append(string.format('{\\an7\\pos(0,0)\\bord0\\shad0\\1c&H%s&}',color))
    a:draw_start(); a:rect_cw(x,y,x+w,y+h); a:draw_stop()
end
local function line(a,x1,y1,x2,y2,width,color)
    local dx,dy=x2-x1,y2-y1
    local len=math.max(1,math.sqrt(dx*dx+dy*dy))
    local nx,ny=-dy/len*width/2,dx/len*width/2
    a:new_event(); a:append('{\\an7\\pos(0,0)\\bord0\\shad0\\1c&H'..color..'&}')
    a:draw_start(); a:move_to(x1+nx,y1+ny);a:line_to(x2+nx,y2+ny)
    a:line_to(x2-nx,y2-ny);a:line_to(x1-nx,y1-ny);a:line_to(x1+nx,y1+ny);a:draw_stop()
end
local function text(a,x,y,size,value)
    a:new_event()
    a:append(string.format('{\\an5\\pos(%g,%g)\\fs%g\\fnSegoe UI\\bord0\\shad0\\1c&HEEEEEE&}',x,y,size))
    a:append(mp.command_native({'escape-ass',value}))
end

render = function()
    local d,s,top,bw=geometry()
    if d.w<=0 or d.h<=0 then return end
    local a=assdraw.ass_new()
    if top>0 then
        rect(a,0,0,d.w,top,'202020')
        local hover=mouse.hover and button_at(mouse.x,mouse.y)
        if hover then rect(a,d.w-(4-hover)*bw,0,bw,top,hover==3 and '3030C4' or '383838') end
        local title=mp.get_property('filename','mpv')
        local max_chars=math.max(0,math.floor((d.w-6*bw)/(8*s)))
        -- UTF-8 truncation prevents broken Chinese filenames.
        local chars={}; for c in title:gmatch('[%z\1-\127\194-\244][\128-\191]*') do chars[#chars+1]=c end
        if #chars>max_chars then title=table.concat(chars,'',1,math.max(0,max_chars-1))..'…' end
        if max_chars>3 then text(a,d.w/2,top/2,14*s,title) end
        local cy=top/2
        local x=d.w-2.5*bw
        line(a,x-5*s,cy,x+5*s,cy,1.2*s,'EEEEEE')
        x=d.w-1.5*bw
        local half=5*s
        if mp.get_property_native('window-maximized') then
            line(a,x-2*s,cy-7*s,x+7*s,cy-7*s,s,'EEEEEE')
            line(a,x+7*s,cy-7*s,x+7*s,cy+2*s,s,'EEEEEE')
            x=x-2*s;cy=cy+2*s
        end
        line(a,x-half,cy-half,x+half,cy-half,s,'EEEEEE')
        line(a,x+half,cy-half,x+half,cy+half,s,'EEEEEE')
        line(a,x+half,cy+half,x-half,cy+half,s,'EEEEEE')
        line(a,x-half,cy+half,x-half,cy-half,s,'EEEEEE')
        x=d.w-.5*bw;cy=top/2
        line(a,x-5*s,cy-5*s,x+5*s,cy+5*s,1.2*s,'EEEEEE')
        line(a,x-5*s,cy+5*s,x+5*s,cy-5*s,1.2*s,'EEEEEE')
    end
    if image_mode and mouse.hover and mouse.y>=top then
        -- A local vector cursor: open palm / closed grip, never changes the OS cursor theme.
        a:new_event()
        a:append(string.format('{\\an7\\pos(%g,%g)\\fscx%g\\fscy%g\\bord1.1\\shad0\\1c&HFFFFFF&\\3c&H303030&}',mouse.x-12*s,mouse.y-12*s,100*s,100*s))
        a:append('{\\p1}')
        if dragging and not dragging.button then
            a:append('m 6 12 l 6 9 b 6 6 10 6 10 9 l 10 7 b 10 4 14 4 14 7 b 15 4 18 5 18 8 b 20 6 23 8 23 11 l 23 17 b 23 22 20 25 17 26 l 9 26 b 5 24 3 20 2 17 b 0 13 3 11 6 15 l 6 12')
        else
            a:append('m 7 16 l 5 7 b 4 3 7 2 8 6 l 10 13 l 9 3 b 9 0 13 0 13 3 l 14 12 l 15 4 b 15 1 19 2 18 5 l 18 13 l 20 8 b 21 5 24 7 23 10 l 22 19 b 21 24 18 27 14 28 l 10 28 b 6 26 4 22 2 19 b 0 15 3 13 5 16 l 7 18 l 7 16')
        end
        a:draw_stop()
    end
    ui.res_x=d.w;ui.res_y=d.h;ui.data=a.text;ui:update()
end

local function update_layout()
    local d,s,top=geometry()
    if d.h>0 then
        local ratio=math.min(.3,top/d.h)
        if math.abs(mp.get_property_number('video-margin-ratio-top',0)-ratio)>.00001 then
            mp.set_property_number('video-margin-ratio-top',ratio)
        end
    end
    update_input();render()
end

mp.register_script_message('zoom',function(amount)
    if not image_mode then return end
    local d,s,top=geometry()
    if mouse.hover and mouse.y<top then return end
    local old=mp.get_property_number('video-zoom',0)
    local new=clamp(old+(tonumber(amount) or 0),-4,6)
    local factor=2^(new-old)
    local w=d.w-(d.ml or 0)-(d.mr or 0)
    local h=d.h-(d.mt or 0)-(d.mb or 0)
    if w<=0 or h<=0 then return end
    local mx=mouse.hover and mouse.x or d.w/2
    local my=mouse.hover and mouse.y or (d.h+top)/2
    local px=(mp.get_property_number('video-pan-x',0)*w+((d.ml or 0)+w/2-mx)*(factor-1))/(w*factor)
    local py=(mp.get_property_number('video-pan-y',0)*h+((d.mt or 0)+h/2-my)*(factor-1))/(h*factor)
    mp.set_property_number('video-zoom',new)
    mp.set_property_number('video-pan-x',clamp(px,-3,3))
    mp.set_property_number('video-pan-y',clamp(py,-3,3))
end)

mp.register_script_message('file-mode',function(mode)
    image_mode=mode=='image';dragging=nil
    reset_view()
    mp.set_property('window-dragging',image_mode and 'no' or original_drag)
    mp.set_property('osd-level',image_mode and '0' or original_osd)
    mp.set_property('taskbar-progress',image_mode and 'no' or original_taskbar)
    mp.set_property('cursor-autohide',image_mode and 'no' or original_cursor)
    cursor_hidden=false
    update_layout()
end)
mp.observe_property('mouse-pos','native',function(_,p)
    if not p then return end
    mouse=p
    if dragging and dragging.x then
        mp.set_property_number('video-pan-x',clamp(dragging.panx+(p.x-dragging.x)/dragging.w,-3,3))
        mp.set_property_number('video-pan-y',clamp(dragging.pany+(p.y-dragging.y)/dragging.h,-3,3))
    end
    if not p.hover then dragging=nil end
    update_input();render()
end)
for _,name in ipairs({'osd-dimensions','fullscreen','display-hidpi-scale'}) do
    mp.observe_property(name,'native',update_layout)
end
for _,name in ipairs({'filename','window-maximized'}) do mp.observe_property(name,'native',render) end
mp.add_key_binding(nil,'reset-image',reset_view)
