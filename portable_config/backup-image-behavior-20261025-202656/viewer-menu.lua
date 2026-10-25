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
local function cmd(...) local c={...};return function() mp.commandv(unpack(c)) end end
local function action(text,fn,hint,checked) return {text=text,fn=fn,hint=hint,checked=checked} end
local function command(text,...) return action(text,cmd('no-osd',...)) end
local function submenu(text,children) return {text=text,children=children} end
local function bool(name) return mp.get_property_native(name,false) end
local function toggle(text,name) return action(text,cmd('no-osd','cycle',name),nil,bool(name)) end
local function helper(mode)
    mp.set_property_native('user-data/viewer/native-dialog-open',true)
    local resultpath=utils.join_path(os.getenv('TEMP'),string.format('mpv-open-%d-%d.json',mp.get_property_number('pid'),mp.get_time()*1000000))
    mp.command_native_async({name='subprocess',playback_only=false,capture_stdout=true,capture_stderr=true,
        args={mp.find_config_file('script-modules/viewer-dialog.exe'),mode,tostring(mp.get_property_number('pid')),resultpath}},function(ok,r)
        local f=io.open(resultpath,'rb');local raw=f and f:read('*a');if f then f:close() end;os.remove(resultpath)
        local data=raw and utils.parse_json(raw)
        mp.set_property_native('user-data/viewer/native-dialog-open',false)
        if data and data.status=='opened' then
            if mode=='subtitle' then mp.commandv('sub-add',data.path) else mp.commandv('loadfile',data.path,'replace') end
        elseif not data or data.status~='cancelled' then mp.commandv('script-message-to','viewer_feedback','toast','无法打开文件') end
    end)
end
local function tracks(kind)
    local entries={action('自动选择',cmd('set',kind=='audio' and 'aid' or kind=='video' and 'vid' or 'sid','auto'))}
    local prop=kind=='audio' and 'aid' or kind=='video' and 'vid' or 'sid'
    entries[#entries+1]=action('关闭',cmd('set',prop,'no'),nil,mp.get_property(prop)=='no')
    for _,t in ipairs(mp.get_property_native('track-list') or {}) do
        if t.type==kind then
            local track=t
            local name=(t.title or t.lang or ('轨道 '..t.id))..(t.codec and ' · '..t.codec or '')
            entries[#entries+1]=action(name,function() mp.set_property_number(prop,track.id) end,nil,t.selected)
        end
    end
    return entries
end
local function chapters()
    local entries={}
    for i,c in ipairs(mp.get_property_native('chapter-list') or {}) do
        local index=i-1
        entries[#entries+1]=action(c.title or ('章节 '..i),function() mp.set_property_number('chapter',index) end,nil,mp.get_property_number('chapter')==index)
    end
    return entries
end
local function root()
    local photo=bool('user-data/viewer/is-image')
    return {
        action(bool('pause') and '播放' or '暂停',cmd('no-osd','cycle','pause'),'空格'),
        submenu('打开',function() return {action('打开媒体文件…',function() helper('open') end),action('加载字幕…',function() helper('subtitle') end),command('停止播放','stop')} end),
        submenu('播放列表',function() return {
            action('搜索 / 选择播放项目',cmd('script-binding','select/select-playlist')),
            command('上一个文件','playlist-prev','weak'),command('下一个文件','playlist-next','weak'),
            action('循环列表',cmd('cycle-values','loop-playlist','inf','no'),nil,mp.get_property('loop-playlist')~='no'),
            command('打乱顺序','playlist-shuffle')} end),
        submenu('播放控制',function()
            local rates={};for _,v in ipairs({.5,.75,1,1.25,1.5,2,3}) do rates[#rates+1]=action(v..'×',cmd('no-osd','set','speed',v),nil,mp.get_property_number('speed')==v) end
            return {submenu('播放速度',function() return rates end),command('后退 5 秒','seek',-5,'relative+exact'),command('前进 5 秒','seek',5,'relative+exact'),
                command('上一帧','frame-back-step'),command('下一帧','frame-step'),
                action('循环当前文件',cmd('cycle-values','loop-file','inf','no'),nil,mp.get_property('loop-file')~='no')}
        end),
        submenu('章节',chapters),
        submenu(photo and '图片' or '视频',function() return {submenu('视频轨道',function() return tracks('video') end),
            command('顺时针旋转','cycle-values','video-rotate','90','180','270','0'),
            command('放大','add','video-zoom',.16),command('缩小','add','video-zoom',-.16),
            action('重置视图',cmd('script-binding','viewer_ui/reset-image')),
            submenu('画面比例',function() return {command('原始比例','set','video-aspect-override','-1'),command('16:9','set','video-aspect-override','16:9'),command('4:3','set','video-aspect-override','4:3')} end)} end),
        submenu('音频',function() return {toggle('静音','mute'),command('增大音量','add','volume',5),command('减小音量','add','volume',-5),
            submenu('音轨',function() return tracks('audio') end),command('音频提前 0.1 秒','add','audio-delay',-.1),command('音频延后 0.1 秒','add','audio-delay',.1),command('重置音频延迟','set','audio-delay',0)} end),
        submenu('字幕',function() return {toggle('显示字幕','sub-visibility'),submenu('字幕轨道',function() return tracks('sub') end),
            action('加载字幕…',function() helper('subtitle') end),command('字幕提前 0.1 秒','add','sub-delay',-.1),command('字幕延后 0.1 秒','add','sub-delay',.1),
            command('重置字幕延迟','set','sub-delay',0),command('增大字幕','add','sub-scale',.1),command('缩小字幕','add','sub-scale',-.1)} end),
        submenu('窗口',function() return {action(bool('fullscreen') and '退出全屏' or '全屏',cmd('no-osd','cycle','fullscreen'),'F11'),
            action(bool('window-maximized') and '还原窗口' or '最大化',cmd('script-message-to','viewer_ui','toggle-window-size')),
            toggle('窗口置顶','ontop'),command('最小化','set','window-minimized','yes')} end),
        action('媒体信息',cmd('script-message-to','viewer_ui','toggle-info'),'I'),
        action('截图另存为…',cmd('script-message-to','viewer_feedback','screenshot'),'S'),
        submenu('配置方案',function()
            local entries={};for _,p in ipairs(mp.get_property_native('profile-list') or {}) do
                if p.name~='default' and p.name~='pseudo-gui' then entries[#entries+1]=command(p['profile-desc'] or p.name,'apply-profile',p.name) end
            end;return entries
        end),
        command('退出播放器','quit'),command('保存进度并退出','quit-watch-later'),
    }
end
local function rect(a,x,y,w,h,c,alpha,r)
    a:new_event();a:pos(0,0);a:an(7);a:append(string.format('{\\bord0\\shad0\\1c&H%s&\\1a&H%02X&}',c,alpha or 0))
    a:draw_start();a:round_rect_cw(x,y,x+w,y+h,r or 0,r or 0);a:draw_stop()
end
local function text(a,x,y,size,value,color,align,clip)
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
    local a=assdraw.ass_new()
    rect(a,x-2*s,y-2*s,w+4*s,h+4*s,'101010',100,11*s)
    rect(a,x,y,w,h,'282828',12,9*s)
    if head>0 then text(a,x+16*s,y+head/2+pad,18*s,'‹  '..title);rect(a,x+12*s,y+head+pad,w-24*s,s,'494949',90) end
    for n=1,count do
        local i=n+offset;local item=items[i];local ry=y+pad+head+(n-1)*row
        if i==selected and not item.disabled then rect(a,x+5*s,ry,w-10*s,row,'505050',45,5*s) end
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
    mp.set_property_native('user-data/viewer/context-menu-layout',layout)
    overlay.res_x=d.w;overlay.res_y=d.h;overlay.data=a.text;overlay:update()
end
local function bind(key,name,fn,options)
    name='viewer-menu-'..name;bindings[#bindings+1]=name;mp.add_forced_key_binding(key,name,fn,options)
end
close=function()
    open=false;overlay:remove()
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
    if open then close();return end
    if bool('user-data/mpv/console/open') then return end
    local p=mp.get_property_native('mouse-pos') or {x=100,y=100}
    origin={x=p.x,y=p.y};items=root();stack={};title='';selected=0;offset=0;open=true
    mp.set_property_native('user-data/viewer/context-menu-open',true)
    mp.commandv('script-message-to','video_keys','cancel-hold')
    -- Allow other scripts to relinquish their region bindings first.
    mp.add_timeout(.02,function()
        if not open then return end
        bind('MBTN_LEFT','click',function(e)
            if e.event~='up' and e.event~='press' then return end
            local i=hit(mp.get_property_native('mouse-pos') or p)
            if not i then close() elseif i==0 then if #stack>0 then back() end else selected=i;activate() end
        end,{complex=true})
        bind('MBTN_LEFT_DBL','double',function() end)
        bind('MBTN_RIGHT','right-click',close)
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
mp.observe_property('mouse-pos','native',function(_,p)
    if open and p then local i=hit(p);if i and i>0 and i~=selected then selected=i;draw() end end
end)
for _,prop in ipairs({'osd-dimensions','display-hidpi-scale'}) do mp.observe_property(prop,'native',draw) end
mp.observe_property('focused','bool',function(_,focused) if open and focused==false then close() end end)
mp.register_event('end-file',function() if open then close() end end)
