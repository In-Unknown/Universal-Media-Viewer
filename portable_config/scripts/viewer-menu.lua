local viewer_scene=assert(loadfile(mp.find_config_file('script-modules/viewer-scene.lua')))()
-- Cascading context menus: independent panels and explicit hover/click state.
local assdraw=require 'mp.assdraw'
local viewport=assert(loadfile(mp.find_config_file('script-modules/viewer-viewport.lua')))()
local overlay=mp.create_osd_overlay('ass-events');overlay.z=5000
local motion=assert(loadfile(mp.find_config_file('script-modules/viewer-motion.lua')))()
local glass=assert(loadfile(mp.find_config_file('script-modules/viewer-menu-glass.lua')))()
local style=assert(loadfile(mp.find_config_file('script-modules/viewer-style.lua')))()
local root=assert(loadfile(mp.find_config_file('script-modules/viewer-menu-items.lua')))()
local open=false
local panels,bindings={},{}
local origin={x=0,y=0}
local layout,draw,close
local binding_timer
local active=1
local function kill(which)
    if which then which:kill() end
end
local function trim(depth)
    for i=#panels,depth+1,-1 do panels[i].scroll.loop.stop();panels[i]=nil end
    active=math.min(active,depth)
end
local function panel(items,parent)
    if #items==0 then items={{text='暂无可用项目',disabled=true}} end
    local p={items=items,selected=0,parent=parent,scroll=motion.new()}
    p.scroll.loop=motion.loop(function(now)
        if not open then return false end
        if p.scroll:update(now) then draw() end
        return p.scroll:moving()
    end)
    return p
end
local function rect(a,x,y,w,h,c,alpha,r,clip)
    a:new_event();a:pos(0,0);a:an(7);a:append(string.format('{\\bord0\\shad0\\1c&H%s&\\1a&H%02X&}',c,alpha or 0))
    if clip then a:append(clip) end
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
    local d=mp.get_property_native('osd-dimensions');if not viewport.valid(d) then return end
    local s=math.max(1,math.min(4,mp.get_property_number('display-hidpi-scale',1)))
    local a=assdraw.ass_new()
    local layouts={}
    local direction=1
    for depth,p in ipairs(panels) do
        local items,selected,scrolling=p.items,p.selected,p.scroll
        local row,pad,head=34*s,8*s,0
        local w=math.min(276*s,math.max(1,(d.w-16*s)/math.max(2,#panels)))
        local count=math.max(1,math.min(#items,math.floor((d.h-32*s-2*pad)/row)))
        scrolling:limit(0,math.max(0,#items-count));local offset=scrolling.value
        local h=count*row+pad*2
        local x,y=origin.x,origin.y
        if depth==1 and #panels>1 and x+#panels*w>d.w-8*s and x-(#panels-1)*w<8*s then
            x=math.max(8*s,d.w-#panels*w-8*s)
        end
        if depth>1 then
            local prev=layouts[depth-1]
            x=prev.x+direction*w
            y=prev.y+(p.parent-1-prev.offset)*row
        end
        x=math.max(8*s,math.min(x,d.w-w-8*s));y=math.max(8*s,math.min(y,d.h-h-8*s))
        if depth==1 and x+#panels*w>d.w-8*s then direction=-1 end
        layout={x=x,y=y,w=w,h=h,row=row,pad=pad,head=0,count=count,s=s,offset=offset,items={},mode=p.mode}
        p.layout=layout;layouts[depth]=layout
        if depth==1 then glass.show(layout,d) end
    -- Soft outer shadow, translucent charcoal glass and a fine lit rim.
    style.shadow(a,x,y,w,h,9*s,s,.28)
    rect(a,x,y,w,h,'858585',158,9*s)
    rect(a,x+s,y+s,w-2*s,h-2*s,'242424',depth==1 and 55 or 0,8*s)
    local clip=string.format('{\\clip(%g,%g,%g,%g)}',x,y+pad+head,x+w,y+pad+head+count*row)
    for i=math.floor(offset)+1,math.min(#items,math.ceil(offset+count)) do
        local item=items[i];local ry=y+pad+head+(i-1-offset)*row
        if i==selected and not item.disabled then rect(a,x+5*s,ry,w-10*s,row,'C0C0C0',204,5*s,clip) end
        local c=item.disabled and '888888' or 'EEEEEE'
        if item.checked then text(a,x+16*s,ry+row/2,16*s,'✓','97CE48',4,{x=x,y=math.max(ry,y+pad+head),w=w,h=math.min(ry+row,y+pad+head+count*row)-math.max(ry,y+pad+head)}) end
        local hint=item.children and '›' or item.hint
        local reserve=hint and (item.children and 22*s or 56*s) or 8*s
        text(a,x+36*s,ry+row/2,18*s,item.text,c,4,{x=x+36*s,y=math.max(ry,y+pad+head),w=w-48*s-reserve,h=math.min(ry+row,y+pad+head+count*row)-math.max(ry,y+pad+head)})
        if hint then text(a,x+w-16*s,ry+row/2,item.children and 23*s or 14*s,hint,'BBBBBB',6,{x=x,y=math.max(ry,y+pad+head),w=w,h=math.min(ry+row,y+pad+head+count*row)-math.max(ry,y+pad+head)}) end
        layout.items[#layout.items+1]={text=item.text,index=i,y=ry,disabled=item.disabled or false}
    end
    if offset>0 then text(a,x+w/2,y+4*s,12*s,'⌃','CCCCCC') end
    if offset+count<#items then text(a,x+w/2,y+h-3*s,12*s,'⌄','CCCCCC') end
    style.scroll(a,{x=x+5*s,y=y+pad+head,w=w-10*s,h=count*row},offset*row,math.max(0,#items-count)*row,s)
    end
    local result={}
    for k,v in pairs(layouts[1]) do result[k]=v end
    result.panels=layouts
    mp.set_property_native('user-data/viewer/context-menu-layout',result)
    overlay.res_x=d.w;overlay.res_y=d.h;overlay.data=a.text;viewport.publish(overlay)
end
local function bind(key,name,fn,options)
    name='viewer-menu-'..name;bindings[#bindings+1]=name;mp.add_forced_key_binding(key,name,fn,options)
end
close=function()
    kill(binding_timer);binding_timer=nil
    trim(0);open=false;overlay:remove();glass.hide()
    for _,name in ipairs(bindings) do mp.remove_key_binding(name) end;bindings={}
    mp.set_property_native('user-data/viewer/context-menu-open',false)
    mp.set_property_native('user-data/viewer/context-menu-layout',{})
end
local function expand(depth,index,mode)
    trim(depth)
    local p=panels[depth];local item=p.items[index]
    if not item or item.disabled or not item.children then return end
    p.selected=index
    local child=panel(item.children(),index);child.mode=mode
    panels[depth+1]=child;draw()
end
local function hit(pos)
    for depth=#panels,1,-1 do
        local l=panels[depth].layout
        if l and pos.x>=l.x and pos.x<=l.x+l.w and pos.y>=l.y and pos.y<=l.y+l.h then
            local i=math.floor((pos.y-l.y-l.pad)/l.row+l.offset)+1
            if pos.y<l.y+l.pad or pos.y>=l.y+l.pad+l.count*l.row then i=0 end
            return depth,i
        end
    end
end
local function activate(depth,index,click)
    local p=panels[depth];local item=p and p.items[index]
    if not item or item.disabled then return end
    active=depth;p.selected=index
    if item.children then
        local child=panels[depth+1]
        if click and child and child.parent==index then
            trim(depth);draw()
        else
            expand(depth,index,'click')
            if not click then active=depth+1;panels[active].selected=1;draw() end
        end
    else close();if item.fn then item.fn() end end
end
local function hover(pos)
    if not open or not pos then return end
    local depth,index=hit(pos)
    if not depth then return end
    active=depth
    local p=panels[depth]
    if index>0 and p.selected~=index then p.selected=index;draw() end
end
local function move(delta)
    local p=panels[active];if not p then return end
    trim(active)
    p.selected=math.max(1,math.min(#p.items,p.selected+delta));p.hovered=nil
    local target=p.scroll.target
    if p.selected<=target then target=p.selected-1
    elseif p.layout and p.selected>target+p.layout.count then target=p.selected-p.layout.count end
    p.scroll:to(target);p.scroll.loop.wake();draw()
end
local function back()
    if active>1 then trim(active-1);draw() else close() end
end
local function show()
    if mp.get_property_native('user-data/mpv/console/open',false) then return end
    if open then close() end
    local pos=mp.get_property_native('mouse-pos') or {x=100,y=100}
    origin={x=pos.x,y=pos.y};panels={panel(root())};active=1;open=true
    mp.set_property_native('user-data/viewer/context-menu-open',true)
    mp.commandv('script-message-to','video_keys','cancel-hold')
    binding_timer=mp.add_timeout(.02,function()
        binding_timer=nil;if not open then return end
        bind('MBTN_LEFT','click',function(e)
            if e.event~='up' and e.event~='press' then return end
            local depth,index=hit(mp.get_property_native('mouse-pos') or pos)
            if not depth then close() elseif index>0 then activate(depth,index,true) end
        end,{complex=true})
        bind('MBTN_LEFT_DBL','double',function() end)
        bind('MBTN_RIGHT','right-click',show);bind('ESC','escape',close)
        bind('UP','up',function() move(-1) end,{repeatable=true})
        bind('DOWN','down',function() move(1) end,{repeatable=true})
        bind('LEFT','back',back)
        bind('RIGHT','forward',function() local p=panels[active];if p and p.items[p.selected] and p.items[p.selected].children then activate(active,p.selected,false) end end)
        bind('ENTER','enter',function() activate(active,panels[active].selected,false) end)
        bind('WHEEL_UP','wheel-up',function() move(-1) end,{repeatable=true})
        bind('WHEEL_DOWN','wheel-down',function() move(1) end,{repeatable=true})
    end)
    draw()
end
mp.add_key_binding('MBTN_RIGHT','context-menu',show)
mp.add_key_binding('MENU','context-menu-key',show)
mp.register_script_message('toggle',show);mp.register_script_message('close',close)
mp.observe_property('mouse-pos','native',function(_,p) hover(p) end)
for _,prop in ipairs({'osd-dimensions','display-hidpi-scale','window-minimized'}) do mp.observe_property(prop,'native',draw) end
local had_focus=mp.get_property_native('focused',false)
mp.observe_property('focused','bool',function(_,focused)
    if open and had_focus and focused==false then close() end
    had_focus=focused
end)
mp.register_event('end-file',function() if open then close() end end)

viewer_scene.on_target(function() draw() end)
