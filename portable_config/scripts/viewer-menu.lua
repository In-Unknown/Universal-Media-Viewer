-- Compact Chinese context menu, drawn at physical display DPI with the same
-- charcoal surfaces and Segoe typography as the viewer. Playlist search is
-- deliberately delegated to the existing translucent searchable menu.
local assdraw,utils=require 'mp.assdraw',require 'mp.utils'
local overlay=mp.create_osd_overlay('ass-events');overlay.z=5000
local open=false
local items,stack={},{}
local title='';local selected,offset=1,0
local origin={x=0,y=0};local layout
local draw,close,show
local bindings={}
local binding_timer
local glass=assert(loadfile(mp.find_config_file('script-modules/viewer-menu-glass.lua')))()
local style=assert(loadfile(mp.find_config_file('script-modules/viewer-style.lua')))()
local root=assert(loadfile(mp.find_config_file('script-modules/viewer-menu-items.lua')))()
local function rect(a,x,y,w,h,c,alpha,r)
    a:new_event();a:pos(0,0);a:an(7);a:append(string.format('{\\bord0\\shad0\\1c&H%s&\\1a&H%02X&}',c,alpha or 0))
    a:draw_start();a:round_rect_cw(x,y,x+w,y+h,r or 0,r or 0);a:draw_stop()
end
local function text(a,x,y,size,value,color,align,clip)
    size=style.font(size,layout and layout.s or 1)
    a:new_event();a:pos(x,y);a:an(align or 4)
    a:append(string.format('{\\fnSegoe UI\\fs%g\\bord0\\shad0\\1c&H%s&}',size,color or 'EEEEEE'))
    if clip then a:append(string.format('{\\clip(%g,%g,%g,%g)}',clip.x,clip.y,clip.x+clip.w,clip.y+clip.h)) end
    a:append(mp.command_native({'escape-ass',value}))
end
draw=function()
    if not open then return end
    local d=mp.get_property_native('osd-dimensions');if not d or d.w<=0 then return end
    local s=math.max(1,math.min(4,mp.get_property_number('display-hidpi-scale',1)))
    local row,pad,head=34*s,8*s,#stack>0 and 40*s or 0
    local w=math.min(276*s,d.w-16*s)
    local count=math.max(1,math.min(#items,math.floor((d.h-32*s-head-2*pad)/row)))
    offset=math.max(0,math.min(offset,#items-count))
    local h=count*row+pad*2+head
    local x=math.max(8*s,math.min(origin.x,d.w-w-8*s));local y=math.max(8*s,math.min(origin.y,d.h-h-8*s))
    layout={x=x,y=y,w=w,h=h,row=row,pad=pad,head=head,count=count,s=s,offset=offset,items={}}
    glass.show(layout,d)
    local a=assdraw.ass_new()
    -- Soft outer shadow, translucent charcoal glass and a fine lit rim.
    style.shadow(a,x,y,w,h,9*s,s,.28)
    rect(a,x,y,w,h,'858585',158,9*s)
    rect(a,x+s,y+s,w-2*s,h-2*s,'242424',55,8*s)
    if head>0 then text(a,x+16*s,y+head/2+pad,18*s,'‹  '..title);rect(a,x+12*s,y+head+pad,w-24*s,s,'494949',90) end
    for n=1,count do
        local i=n+offset;local item=items[i];local ry=y+pad+head+(n-1)*row
        if i==selected and not item.disabled then rect(a,x+5*s,ry,w-10*s,row,'C0C0C0',204,5*s) end
        local c=item.disabled and '888888' or 'EEEEEE'
        if item.checked then text(a,x+16*s,ry+row/2,16*s,'✓','97CE48') end
        local hint=item.children and '›' or item.hint
        local reserve=hint and (item.children and 22*s or 56*s) or 8*s
        text(a,x+36*s,ry+row/2,18*s,item.text,c,4,{x=x+36*s,y=ry,w=w-48*s-reserve,h=row})
        if hint then text(a,x+w-16*s,ry+row/2,item.children and 23*s or 14*s,hint,'BBBBBB',6) end
        layout.items[#layout.items+1]={text=item.text,index=i,y=ry,disabled=item.disabled or false}
    end
    if offset>0 then text(a,x+w/2,y+4*s,12*s,'⌃','CCCCCC') end
    if offset+count<#items then text(a,x+w/2,y+h-3*s,12*s,'⌄','CCCCCC') end
    style.scroll(a,{x=x+5*s,y=y+pad+head,w=w-10*s,h=count*row},offset,math.max(0,#items-count),s)
    mp.set_property_native('user-data/viewer/context-menu-layout',layout)
    overlay.res_x=d.w;overlay.res_y=d.h;overlay.data=a.text;overlay:update()
end
local function bind(key,name,fn,options)
    name='viewer-menu-'..name;bindings[#bindings+1]=name;mp.add_forced_key_binding(key,name,fn,options)
end
close=function()
    if binding_timer then binding_timer:kill();binding_timer=nil end
    open=false;overlay:remove()
    glass.hide()
    for _,name in ipairs(bindings) do mp.remove_key_binding(name) end;bindings={}
    mp.set_property_native('user-data/viewer/context-menu-open',false)
end
local function back()
    local p=table.remove(stack)
    if p then items,title,selected,offset=p.items,p.title,p.selected,p.offset;draw() else close() end
end
local function activate()
    local item=items[selected];if not item or item.disabled then return end
    if item.children then
        stack[#stack+1]={items=items,title=title,selected=selected,offset=offset}
        items=item.children();title=item.text;selected=1;offset=0
        if #items==0 then items={{text='暂无可用项目',disabled=true}} end
        draw()
    else close();if item.fn then item.fn() end end
end
local function move(delta)
    selected=math.max(1,math.min(#items,selected+delta))
    if selected<=offset then offset=selected-1 elseif layout and selected>offset+layout.count then offset=selected-layout.count end
    draw()
end
local function hit(p)
    local l=layout;if not l or p.x<l.x or p.x>l.x+l.w or p.y<l.y or p.y>l.y+l.h then return nil end
    if p.y<l.y+l.pad+l.head then return 0 end
    local row=math.floor((p.y-l.y-l.pad-l.head)/l.row)+1
    if row>l.count then return 0 end
    return row+offset
end
show=function()
    if open then
        local p=mp.get_property_native('mouse-pos') or origin
        origin={x=p.x,y=p.y};items=root();stack={};title='';selected=0;offset=0
        draw();return
    end
    if mp.get_property_native('user-data/mpv/console/open',false) then return end
    local p=mp.get_property_native('mouse-pos') or {x=100,y=100}
    origin={x=p.x,y=p.y};items=root();stack={};title='';selected=0;offset=0;open=true
    mp.set_property_native('user-data/viewer/context-menu-open',true)
    mp.commandv('script-message-to','video_keys','cancel-hold')
    -- Allow other scripts to relinquish their region bindings first.
    binding_timer=mp.add_timeout(.02,function()
        binding_timer=nil
        if not open then return end
        bind('MBTN_LEFT','click',function(e)
            if e.event~='up' and e.event~='press' then return end
            local i=hit(mp.get_property_native('mouse-pos') or p)
            if not i then close() elseif i==0 then if #stack>0 then back() end else selected=i;activate() end
        end,{complex=true})
        bind('MBTN_LEFT_DBL','double',function() end)
        bind('MBTN_RIGHT','right-click',show)
        bind('ESC','escape',close);bind('UP','up',function() move(-1) end,{repeatable=true})
        bind('DOWN','down',function() move(1) end,{repeatable=true})
        bind('LEFT','back',back);bind('RIGHT','forward',activate);bind('ENTER','enter',activate)
        bind('WHEEL_UP','wheel-up',function() move(-1) end,{repeatable=true})
        bind('WHEEL_DOWN','wheel-down',function() move(1) end,{repeatable=true})
    end)
    draw()
end
mp.add_key_binding('MBTN_RIGHT','context-menu',show)
mp.add_key_binding('MENU','context-menu-key',show)
mp.register_script_message('toggle',show)
mp.register_script_message('close',close)
mp.observe_property('mouse-pos','native',function(_,p)
    if open and p then local i=hit(p);if i and i>0 and i~=selected then selected=i;draw() end end
end)
for _,prop in ipairs({'osd-dimensions','display-hidpi-scale'}) do mp.observe_property(prop,'native',draw) end
local had_focus=mp.get_property_native('focused',false)
mp.observe_property('focused','bool',function(_,focused)
    if open and had_focus and focused==false then close() end
    had_focus=focused
end)
mp.register_event('end-file',function() if open then close() end end)
