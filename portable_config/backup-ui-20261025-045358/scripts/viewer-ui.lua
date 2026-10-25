-- Photos-like viewer using Windows system glyphs and native cursors.
local assdraw,utils = require 'mp.assdraw',require 'mp.utils'
local native = assert(loadfile(mp.find_config_file('script-modules/viewer-native.lua')))()
local ui = mp.create_osd_overlay('ass-events')
ui.z=2000
local image_mode,dragging,bound,info = false,nil,false,false
local mouse={x=0,y=0,hover=false}
local original={}
for _,p in ipairs({'cursor-autohide','window-dragging','osd-level','taskbar-progress'}) do
    original[p]=mp.get_property(p)
end
local render,update_input,update_layout
local metadata={}
local BG='202020'
local function clamp(v,a,b) return math.max(a,math.min(b,v)) end
local function geometry()
    local d=mp.get_property_native('osd-dimensions') or {w=0,h=0}
    local s=clamp(mp.get_property_number('display-hidpi-scale',1),1,3)
    local fs=mp.get_property_native('fullscreen')
    return d,s,fs and 0 or 44*s,46*s,(image_mode and not fs) and 32*s or 0
end
local function reset_view()
    for _,p in ipairs({'video-zoom','video-pan-x','video-pan-y'}) do mp.set_property_number(p,0) end
end
local function fit_window()
    if mp.get_property_native('fullscreen') or mp.get_property_native('window-maximized') then return end
    local d,s,top,bw,bottom=geometry()
    local w,h=mp.get_property_number('dwidth'),mp.get_property_number('dheight')
    if w and h and h>0 then
        native.fit(w/h,math.floor(top+bottom+.5))
    end
end
local function toggle_info()
    if not image_mode then return end
    info=not info
    mp.set_property_native('user-data/viewer/info-visible',info)
    render()
end
local function button_at(x,y)
    local d,s,top,bw,bottom=geometry()
    if bottom>0 and y>=d.h-bottom and x>=d.w-bw then return 4 end
    if top==0 or y>=top or y<0 or x<d.w-3*bw or x>=d.w then return nil end
    return math.min(3,math.floor((x-(d.w-3*bw))/bw)+1)
end
local function on_left(e)
    local d,s,top,bw,bottom=geometry()
    if e.event=='up' then
        if dragging and dragging.button and button_at(mouse.x,mouse.y)==dragging.button then
            local b=dragging.button
            if b==1 then mp.set_property_native('window-minimized',true)
            elseif b==2 then mp.commandv('cycle','window-maximized')
            elseif b==3 then mp.commandv('quit')
            elseif b==4 then toggle_info() end
        end
        dragging=nil
    elseif e.event=='down' then
        local b=button_at(mouse.x,mouse.y)
        if b then dragging={button=b}
        elseif mouse.y<top then mp.commandv('begin-vo-dragging')
        elseif image_mode and mouse.y<d.h-bottom then
            dragging={x=mouse.x,y=mouse.y,
                panx=mp.get_property_number('video-pan-x',0),pany=mp.get_property_number('video-pan-y',0),
                w=math.max(1,d.w-(d.ml or 0)-(d.mr or 0)),
                h=math.max(1,d.h-(d.mt or 0)-(d.mb or 0))}
        end
    end
    render()
end
update_input=function()
    local d,s,top,bw,bottom=geometry()
    local active=image_mode or (mouse.hover and mouse.y<top)
    if active and not bound then
        mp.add_forced_key_binding('MBTN_LEFT','viewer-left',on_left,{complex=true})
        mp.add_forced_key_binding('MBTN_LEFT_DBL','viewer-double',function()
            local dim,scale,t,buttonwidth,b=geometry()
            if mouse.y<t and not button_at(mouse.x,mouse.y) then mp.commandv('cycle','window-maximized')
            elseif image_mode and mouse.y>=t and mouse.y<dim.h-b then reset_view() end
        end)
        bound=true
    elseif not active and bound and not dragging then
        mp.remove_key_binding('viewer-left');mp.remove_key_binding('viewer-double');bound=false
    end
    native.cursor(image_mode and mouse.hover and mouse.y>=top and mouse.y<d.h-bottom)
end
local function rect(a,x,y,w,h,color)
    if w<=0 or h<=0 then return end
    a:new_event();a:append(string.format('{\\an7\\pos(0,0)\\bord0\\shad0\\1c&H%s&}',color))
    a:draw_start();a:rect_cw(x,y,x+w,y+h);a:draw_stop()
end
local function label(a,x,y,size,value,align,font,maxw)
    a:new_event()
    a:append(string.format('{\\an%d\\pos(%g,%g)\\fs%g\\fn%s\\bord0\\shad0\\1c&HEEEEEE&}',align or 5,x,y,size,font or 'Segoe UI'))
    if maxw then a:append(string.format('{\\clip(%g,%g,%g,%g)}',x,y-size,x+maxw,y+size)) end
    a:append(mp.command_native({'escape-ass',value}))
end
local function glyph(a,x,y,size,value)
    label(a,x,y,size,value,5,'Segoe MDL2 Assets')
end
local function shorten(value,n)
    local chars={}
    for c in value:gmatch('[%z\1-\127\194-\244][\128-\191]*') do chars[#chars+1]=c end
    if #chars>n then return table.concat(chars,'',1,math.max(0,n-1))..'…' end
    return value
end
render=function()
    local d,s,top,bw,bottom=geometry()
    if d.w<=0 or d.h<=0 then return end
    local a=assdraw.ass_new()
    -- Render all exposed canvas and chrome using the SAME OSD color transform.
    -- This avoids the renderer's video/OSD color-space mismatch.
    local x1=clamp(d.ml or 0,0,d.w)
    local x2=clamp(d.w-(d.mr or 0),0,d.w)
    local y1=clamp(d.mt or 0,top,d.h-bottom)
    local y2=clamp(d.h-(d.mb or 0),top,d.h-bottom)
    rect(a,0,top,d.w,y1-top,BG)
    rect(a,0,y2,d.w,d.h-bottom-y2,BG)
    rect(a,0,y1,x1,y2-y1,BG)
    rect(a,x2,y1,d.w-x2,y2-y1,BG)
    if top>0 then
        rect(a,0,0,d.w,top,BG)
        local hover=mouse.hover and button_at(mouse.x,mouse.y)
        if hover and hover<=3 then rect(a,d.w-(4-hover)*bw,0,bw,top,hover==3 and '2311C4' or '383838') end
        local maxchars=math.max(0,math.floor((d.w-6*bw)/(7*s)))
        if maxchars>2 then label(a,d.w/2,top/2,13*s,shorten(mp.get_property('filename','mpv'),maxchars)) end
        glyph(a,d.w-2.5*bw,top/2,10*s,'')
        glyph(a,d.w-1.5*bw,top/2,10*s,mp.get_property_native('window-maximized') and '' or '')
        glyph(a,d.w-.5*bw,top/2,10*s,'')
    end
    if bottom>0 then
        rect(a,0,d.h-bottom,d.w,bottom,BG)
        local summary=metadata.format or ''
        if d.w>180*s then summary=summary..'   |   '..(metadata.dimensions or '') end
        if d.w>330*s then summary=summary..'   |   '..(metadata.size or '') end
        label(a,16*s,d.h-bottom/2,12*s,summary,4,nil,d.w-bw-28*s)
        if mouse.hover and button_at(mouse.x,mouse.y)==4 then rect(a,d.w-bw,d.h-bottom,bw,bottom,'383838') end
        glyph(a,d.w-bw/2,d.h-bottom/2,16*s,'')
    end
    if info and image_mode then
        local pw=math.min(360*s,d.w-24*s)
        local px=d.w-pw-12*s
        local py=top+12*s
        local ph=math.min(240*s,d.h-top-bottom-24*s)
        rect(a,px,py,pw,ph,'2C2C2C')
        label(a,px+18*s,py+28*s,16*s,'文件信息',4)
        local lines={
            mp.get_property('filename',''),
            '格式：'..(metadata.format or ''),
            '尺寸：'..(metadata.dimensions or ''),
            '大小：'..(metadata.size or ''),
            '位置：'..(metadata.directory or ''),
            '点击 ⓘ 或按 I 关闭',
        }
        for i,line in ipairs(lines) do
            if 48*s+i*26*s<ph then
                label(a,px+18*s,py+48*s+i*26*s,12*s,line,4,nil,pw-36*s)
            end
        end
    end
    ui.res_x=d.w;ui.res_y=d.h;ui.data=a.text;ui:update()
end
update_layout=function()
    if mp.get_property_native('window-maximized') and not mp.get_property_native('fullscreen') then
        native.fill_maximized_workarea()
    end
    local d,s,top,bw,bottom=geometry()
    if d.h>0 then
        for p,v in pairs({
            ['video-margin-ratio-top']=math.min(.4,top/d.h),
            ['video-margin-ratio-bottom']=math.min(.3,bottom/d.h),
            ['video-margin-ratio-left']=0,['video-margin-ratio-right']=0,
        }) do
            if math.abs(mp.get_property_number(p,0)-v)>.000001 then mp.set_property_number(p,v) end
        end
    end
    update_input();render()
end
mp.register_script_message('zoom',function(amount)
    if not image_mode then return end
    local d,s,top,bw,bottom=geometry()
    if mouse.hover and (mouse.y<top or mouse.y>=d.h-bottom) then return end
    local old=mp.get_property_number('video-zoom',0)
    local new=clamp(old+(tonumber(amount) or 0),-4,6)
    local factor=2^(new-old)
    local w=d.w-(d.ml or 0)-(d.mr or 0)
    local h=d.h-(d.mt or 0)-(d.mb or 0)
    if w<=0 or h<=0 then return end
    local mx=mouse.hover and mouse.x or d.w/2
    local my=mouse.hover and mouse.y or (d.h+top-bottom)/2
    local px=(mp.get_property_number('video-pan-x',0)*w+((d.ml or 0)+w/2-mx)*(factor-1))/(w*factor)
    local py=(mp.get_property_number('video-pan-y',0)*h+((d.mt or 0)+h/2-my)*(factor-1))/(h*factor)
    mp.set_property_number('video-zoom',new)
    mp.set_property_number('video-pan-x',clamp(px,-3,3))
    mp.set_property_number('video-pan-y',clamp(py,-3,3))
end)
mp.register_script_message('toggle-info',toggle_info)
mp.register_script_message('file-mode',function(mode)
    image_mode=mode=='image';dragging=nil;info=false
    reset_view()
    mp.set_property_native('user-data/viewer/info-visible',false)
    mp.set_property('window-dragging',image_mode and 'no' or original['window-dragging'])
    mp.set_property('osd-level',image_mode and '0' or original['osd-level'])
    mp.set_property('taskbar-progress',image_mode and 'no' or original['taskbar-progress'])
    mp.set_property('cursor-autohide',image_mode and 'no' or original['cursor-autohide'])
    local path=mp.get_property('path','')
    local file=utils.file_info(path)
    local bytes=file and file.size or mp.get_property_number('file-size',0)
    local size=bytes>=1048576 and string.format('%.1f MB',bytes/1048576)
        or (bytes>=1024 and string.format('%.1f KB',bytes/1024) or tostring(bytes)..' B')
    metadata={
        format=(path:match('%.([^./\\]+)$') or mp.get_property('file-format','')):upper(),
        dimensions=string.format('%d × %d',mp.get_property_number('width',0),mp.get_property_number('height',0)),
        size=size,directory=select(1,utils.split_path(path)),
    }
    if image_mode then mp.add_forced_key_binding('i','viewer-info',toggle_info)
    else mp.remove_key_binding('viewer-info') end
    update_layout()
    mp.add_timeout(.08,fit_window)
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
for _,p in ipairs({'osd-dimensions','display-hidpi-scale'}) do mp.observe_property(p,'native',update_layout) end
for _,p in ipairs({'fullscreen','window-maximized'}) do
    mp.observe_property(p,'native',function()
        reset_view();update_layout()
        mp.add_timeout(.1,fit_window)
    end)
end
mp.observe_property('filename','native',render)
mp.register_event('shutdown',native.restore)
mp.add_key_binding(nil,'reset-image',reset_view)
