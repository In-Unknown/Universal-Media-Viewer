-- Cascading context menus: independent panels and explicit hover/click state.
local assdraw=require 'mp.assdraw'
local viewport=assert(loadfile(mp.find_config_file('script-modules/viewer-viewport.lua')))()
local native=assert(loadfile(mp.find_config_file('script-modules/viewer-native.lua')))()
local ffi=require 'ffi'
ffi.cdef[[
void *menu_window_create(VIEW_HWND owner);
void menu_window_destroy(void *);
void menu_window_hide(void *);
int menu_window_present(void *,int,int,int,int,double,double,const char *);
int menu_window_stage(void *,int,int,int,int,double,double,const char *);
int menu_window_commit(void *);
int menu_window_stage_glass(void *,int,int,int,int,double,double,const char *,int,const double *);
int menu_window_input(void *,int *,int *);
int menu_window_bounds(VIEW_HWND, VIEW_RECT *,VIEW_POINT *,VIEW_POINT *);
]]
local dll='script-modules/viewer-menu-raster.dll'
local override=os.getenv('UMV_DEV_MODE')=='1' and os.getenv('UMV_MENU_DLL')
local backend=ffi.load(override or assert(mp.find_config_file(dll) or mp.find_config_file('../build/runtime/portable_config/'..dll)))
local staged=pcall(function() return backend.menu_window_stage end)
local native_glass=pcall(function() return backend.menu_window_stage_glass end)
local window, input_timer
local work=ffi.new('VIEW_RECT[1]')
local client=ffi.new('VIEW_POINT[1]')
local cursor=ffi.new('VIEW_POINT[1]')
local mouse_x,mouse_y=ffi.new('int[1]'),ffi.new('int[1]')
local function prepare()
    local owner=native.handle()
    if not owner then return false end
    if not window then
        window=backend.menu_window_create(owner)
        if window==nil then window=nil;return false end
    end
    return backend.menu_window_bounds(owner,work,client,cursor)~=0
end
local motion=assert(loadfile(mp.find_config_file('script-modules/viewer-motion.lua')))()
local glass=assert(loadfile(mp.find_config_file('script-modules/viewer-menu-glass.lua')))()
local draw_panel=assert(loadfile(mp.find_config_file('script-modules/viewer-menu-drawing.lua')))()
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
draw=function(prepare_only)
    if not open and not prepare_only then return end
    local d=mp.get_property_native('osd-dimensions');if not viewport.valid(d) or mp.get_property_native('window-minimized',false) then close();return end
    local s=math.max(1,math.min(4,mp.get_property_number('display-hidpi-scale',1)))
    local a=assdraw.ass_new()
    local layouts={}
    local left,top=work[0].left-client[0].x,work[0].top-client[0].y
    local right,bottom=work[0].right-client[0].x,work[0].bottom-client[0].y
    local direction=1
    for depth,p in ipairs(panels) do
        local items,selected,scrolling=p.items,p.selected,p.scroll
        local row,pad,head=34*s,8*s,0
        -- This is a desktop popup: reserve column space from the monitor, not the owner window.
        local w=math.min(276*s,math.max(1,((right-left)-16*s)/math.max(2,#panels)))
        local count=math.max(1,math.min(#items,math.floor((math.min(d.h,bottom-top)-32*s-2*pad)/row)))
        scrolling:limit(0,math.max(0,#items-count));local offset=scrolling.value
        local h=count*row+pad*2
        local x,y=origin.x,origin.y
        if depth==1 and #panels>1 and x+#panels*w>right-8*s and x-(#panels-1)*w<left+8*s then
            x=math.max(left+8*s,right-#panels*w-8*s)
        end
        if depth>1 then
            local prev=layouts[depth-1]
            x=prev.x+direction*w
            y=prev.y+(p.parent-1-prev.offset)*row
        end
        x=math.max(left+8*s,math.min(x,right-w-8*s));y=math.max(top+8*s,math.min(y,bottom-h-8*s))
        if depth==1 and x+#panels*w>right-8*s then direction=-1 end
        layout={x=x,y=y,w=w,h=h,row=row,pad=pad,head=0,count=count,s=s,offset=offset,items={},mode=p.mode}
        p.layout=layout;layouts[depth]=layout
    end
    local x0,y0,x1,y1=right,bottom,left,top
    for _,l in ipairs(layouts) do
        x0=math.min(x0,l.x); y0=math.min(y0,l.y)
        x1=math.max(x1,l.x+l.w); y1=math.max(y1,l.y+l.h)
    end
    local margin=math.ceil(24*s)
    x0=math.floor(x0)-margin; y0=math.floor(y0)-margin
    local width,height=math.ceil(x1)-x0+margin,math.ceil(y1)-y0+margin
    for depth,l in ipairs(layouts) do
        l.items={}
        l.x=l.x-x0; l.y=l.y-y0
        draw_panel(a,l,panels[depth],depth)
        l.x=l.x+x0; l.y=l.y+y0
        for _,item in ipairs(l.items) do item.y=item.y+y0 end
    end
    local transfer=mp.get_property('video-target-params/gamma','')
    local gamma=tonumber(transfer:match('^gamma([%d.]+)$')) or 0
    local black=0
    if transfer=='bt.1886' then
        gamma=2.4
        local low=mp.get_property_number('video-target-params/min-luma',0)
        local high=mp.get_property_number('video-target-params/max-luma',0)
        if low>0 and high>low then black=low/high end
    end
    if native_glass then
        local count=math.min(#layouts,8)
        local geometry=ffi.new('double[?]',count*6)
        for i=1,count do
            local l=layouts[i];local at=(i-1)*6
            geometry[at]=l.x-x0;geometry[at+1]=l.y-y0;geometry[at+2]=l.w;geometry[at+3]=l.h
            geometry[at+4]=9*l.s;geometry[at+5]=3*l.s
        end
        if backend.menu_window_stage_glass(window,x0+client[0].x,y0+client[0].y,width,height,gamma,black,a.text,count,geometry)==0 then
            mp.msg.error('菜单背景预绘制失败');if not prepare_only then close() end;return
        end
        if prepare_only then return end
        if backend.menu_window_commit(window)==0 then mp.msg.error('菜单背景提交失败');close();return end
    elseif staged then
        if backend.menu_window_stage(window,x0+client[0].x,y0+client[0].y,width,height,gamma,black,a.text)==0 then
            mp.msg.error('菜单窗口预绘制失败');if not prepare_only then close() end;return
        end
        if prepare_only then return end
        glass.show(layouts,d)
        if backend.menu_window_commit(window)==0 then mp.msg.error('菜单窗口提交失败');close();return end
    else
        if prepare_only then return end
        glass.show(layouts,d)
        if backend.menu_window_present(window,x0+client[0].x,y0+client[0].y,width,height,gamma,black,a.text)==0 then
            mp.msg.error('菜单窗口绘制失败');close();return
        end
    end
    local result={}
    for k,v in pairs(layouts[1]) do result[k]=v end
    result.panels=layouts
    result.backdrop=native_glass and 'popup' or 'shader'
    mp.set_property_native('user-data/viewer/context-menu-layout',result)
end
local function bind(key,name,fn,options)
    name='viewer-menu-'..name;bindings[#bindings+1]=name;mp.add_forced_key_binding(key,name,fn,options)
end
close=function()
    kill(binding_timer);binding_timer=nil
    kill(input_timer);input_timer=nil
    trim(0);open=false
    glass.hide()
    if window then backend.menu_window_hide(window) end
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
    if not prepare() then return end
    local pos=mp.get_property_native('mouse-pos') or {x=cursor[0].x-client[0].x,y=cursor[0].y-client[0].y}
    origin={x=pos.x,y=pos.y};panels={panel(root())};active=1;open=true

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
    if not open then return end
    mp.set_property_native('user-data/viewer/context-menu-open',true)
    input_timer=mp.add_periodic_timer(.01,function()
        for _=1,32 do
            if not open then break end
            local e=backend.menu_window_input(window,mouse_x,mouse_y)
            if e==0 then break end
            local at={x=mouse_x[0]-client[0].x,y=mouse_y[0]-client[0].y}
            if e==1 then hover(at)
            elseif e==2 then
                local depth,index=hit(at)
                if depth and index>0 then activate(depth,index,true) else close() end
            elseif e==3 then close()
            else move(e==4 and -1 or 1) end
        end
    end)
end
mp.add_key_binding('MBTN_RIGHT','context-menu',show)
mp.add_key_binding('MENU','context-menu-key',show)
mp.register_script_message('toggle',show);mp.register_script_message('close',close)
mp.observe_property('mouse-pos','native',function(_,p) hover(p) end)
for _,prop in ipairs({'osd-dimensions','display-hidpi-scale','window-minimized','video-out-params/rotate','keepaspect','video-margin-ratio-top','video-margin-ratio-bottom','video-margin-ratio-left','video-margin-ratio-right'}) do mp.observe_property(prop,'native',function() draw() end) end
local had_focus=mp.get_property_native('focused',false)
mp.observe_property('focused','bool',function(_,focused)
    if open and had_focus and focused==false then close() end
    had_focus=focused
end)
mp.register_event('end-file',function() if open then close() end end)

mp.register_event('shutdown',function()
    if open then close() end
    if window then backend.menu_window_destroy(window);window=nil end
end)

-- Prepare the expensive first font raster before a right click. The native
-- backdrop and foreground are committed together; shaders are a legacy fallback.
local warm_timer
local function warm()
    if open or not staged or not prepare() then return end
    local d=mp.get_property_native('osd-dimensions')
    if not viewport.valid(d) or not mp.get_property_native('vo-configured',false) then return end
    if not native_glass then glass.prepare() end
    panels={panel(root())};active=1;origin={x=0,y=0}
    draw(true)
    trim(0)
end
local function schedule_warm()
    kill(warm_timer)
    warm_timer=mp.add_timeout(.1,function() warm_timer=nil;warm() end)
end
mp.register_event('file-loaded',schedule_warm)
mp.observe_property('vo-configured','bool',function(_,ready) if ready then schedule_warm() end end)
