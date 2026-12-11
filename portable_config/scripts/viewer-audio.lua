local update_icon=assert(loadfile(mp.find_config_file('script-modules/viewer-update-icon.lua')))()
local viewer_scene=assert(loadfile(mp.find_config_file('script-modules/viewer-scene.lua')))()
-- Independent audio scene. Shared contracts: viewer/mode, native window actions,
-- clipboard and Chinese toasts. Image/video rendering stays in viewer-ui.lua.
local assdraw,utils=require 'mp.assdraw',require 'mp.utils'
local function module(name) return assert(loadfile(mp.find_config_file('script-modules/'..name..'.lua')))() end
local art,library,details=module('viewer-audio-art'),module('viewer-audio-library'),module('viewer-audio-info')
local eq,quality=module('viewer-audio-eq'),module('viewer-audio-quality')
local qualityview=module('viewer-audio-quality-view')
local record,playback=module('viewer-audio-record'),module('viewer-audio-playback')
local theme=module('viewer-audio-theme')
local playback_icons=module('viewer-playback-icons')
local lyrics_icons=module('viewer-lyrics-icons')
local lyric_parser=module('viewer-lyrics')
local spectrum=module('viewer-audio-spectrum')
spectrum.layout=module('viewer-spectrum-layout')
local style=module('viewer-style')
local contrast=module('viewer-contrast')
local eqview=module('viewer-audio-eq-view')(eq)
local viewport=module('viewer-viewport')
local native=module('viewer-native');local window=module('viewer-window')(native)
local audio_window=module('viewer-audio-window')(native)
local selection=module('viewer-info-text')
local rate_label=module('viewer-rate-label')
local step_speed=module('viewer-speed-step')
local animation=module('viewer-motion')
local scrolling={pane=animation.new(),eq=animation.new(),lyrics=animation.new(),reveal=false,entries=nil}
local overlay=mp.create_osd_overlay('ass-events');overlay.z=2100
local turntable=mp.create_osd_overlay('ass-events');turntable.z=2097
local motion=mp.create_osd_overlay('ass-events');motion.z=2099
local seekbar=mp.create_osd_overlay('ass-events');seekbar.z=2101
local active,bound=false,false
local dimensions=mp.get_property_native('osd-dimensions') or {w=0,h=0}
mp.observe_property('osd-dimensions','native',function(_,d) if viewport.valid(d) then dimensions=d end end)
local item,sections,queue={}, {}, {}
local mouse={x=-1,y=-1,hover=false};local regions={};local layout={}
local drawer,target,progress,scroll=nil,nil,0,0
local volume_until,angle,last_tick=0,0,mp.get_time()
local pressed,query,search_focus=nil,'',false
local search_edit=module('viewer-search-edit')
local search_hover=animation.new(0,.16)
local search_active=animation.new(0,.18)
search_hover:limit(0,1);search_active:limit(0,1)
local dirty=true;local last_turntable,info_height=nil,0
local lyric_lines,lyrics_on={},false
local lyric_scroll,lyric_hold,lyric_auto,lyric_timed=0,0,true,false
local eq_open=false
local render,bind,open_drawer,rebuild_queue,focus_search,lyrics
local animation_timer
local cover_geometry,quality_label=nil,'标准'
local audio_list_generation=0
local text_cache={}
local last_cover_update=0
local hover_key=''
local hover_target
local audio_speed,saved_speed=nil,nil
local media_clock={position=0,at=0,paused=true,speed=1,direction=1}
local dynamic_dirty=true
local scene_record,public_layout
local perf={renders=0,motion=0,seek=0,render_ms=0,max_render_ms=0}
-- Hot rendering paths read the observer snapshot. Synchronous property reads
-- otherwise serialize dozens of tiny calls with the playback thread per frame.
local viewprops={}
for _,name in ipairs({'pause','mute','volume','duration','speed','audio-params/samplerate','display-hidpi-scale',
    'window-maximized','window-minimized','fullscreen','user-data/viewer/debug-info',
    'user-data/viewer/context-menu-open','user-data/mpv/console/open'}) do
    viewprops[name]=mp.get_property_native(name)
    mp.observe_property(name,'native',function(_,value)
        viewprops[name]=value
        if name=='user-data/viewer/context-menu-open' then
            if not value then mouse=mp.get_property_native('mouse-pos') or mouse end
            dirty=true
        end
    end)
end
local function viewprop(name,fallback)
    local value=viewprops[name];if value==nil then return fallback end;return value
end
local RED,WHITE,MUTED='4949FF','F3F3F3','AAAAAA'
local function clamp(x,a,b) return math.max(a,math.min(b,x)) end
local escaped={};local escape_count=0
local function esc(v)
    v=tostring(v or '');if escaped[v] then return escaped[v] end
    if escape_count>1500 then escaped={};escape_count=0 end
    local out=mp.command_native({'escape-ass',v});escaped[v]=out;escape_count=escape_count+1;return out
end
local function media_time(now)
    local advance=media_clock.paused and 0 or math.min(.25,math.max(0,now-media_clock.at))*media_clock.speed*media_clock.direction
    return math.max(0,media_clock.position+advance)
end
local function inside(x,y,b) return b and x>=b.x and x<b.x+b.w and y>=b.y and y<b.y+b.h end
local function time(v) v=math.max(0,v or 0);return string.format('%02d:%02d',math.floor(v/60),math.floor(v)%60) end
local function toast(v) mp.commandv('script-message-to','viewer_feedback','toast',v) end
local function refresh_quality()
    quality_label,qualityview.facts=quality.assess(item);qualityview.label=quality_label
end
local function rect(a,x,y,w,h,c,alpha,r,clip)
    if w<=0 or h<=0 then return end
    a:new_event();a:pos(0,0);a:an(7)
    a:append(string.format('{\\bord0\\shad0\\1c&H%s&\\1a&H%02X&%s}',c,alpha or 0,clip or ''))
    a:draw_start();a:round_rect_cw(x,y,x+w,y+h,r or 0,r or 0);a:draw_stop()
end
local function text(a,x,y,size,value,color,align,clip)
    size=style.font(size,layout.s or 1)
    a:new_event();a:pos(x,y);a:an(align or 4)
    a:append(string.format('{\\fnSegoe UI\\fs%g\\bord0\\shad0\\1c&H%s&\\q2}',size,color or WHITE))
    a:append(contrast.tags(x,y,size,color or WHITE))
    if clip then a:append(string.format('{\\clip(%g,%g,%g,%g)}',clip.x,clip.y,clip.x+clip.w,clip.y+clip.h)) end
    a:append(esc(value))
end
local function circle(a,x,y,r,c,alpha,inner)
    a:new_event();a:pos(0,0);a:an(7);a:append(string.format('{\\bord0\\shad0\\1c&H%s&\\1a&H%02X&}',c,alpha or 0))
    a:draw_start();a:round_rect_cw(x-r,y-r,x+r,y+r,r,r)
    if inner then a:round_rect_ccw(x-inner,y-inner,x+inner,y+inner,inner,inner) end
    a:draw_stop()
end
local function stroke(a,points,width,color)
    -- Explicit filled quads avoid ASS closing an open stroke into a triangle.
    a:new_event();a:pos(0,0);a:an(7);a:append('{\\bord0\\shad0\\1c&H'..color..'&}');a:draw_start()
    for i=2,#points do
        local p,q=points[i-1],points[i];local dx,dy=q[1]-p[1],q[2]-p[2]
        local len=math.sqrt(dx*dx+dy*dy)
        if len>0 then
            local nx,ny=-dy/len*width/2,dx/len*width/2
            a:move_to(p[1]-nx,p[2]-ny);a:line_to(q[1]-nx,q[2]-ny);a:line_to(q[1]+nx,q[2]+ny);a:line_to(p[1]+nx,p[2]+ny)
            local r=width/2;a:round_rect_cw(q[1]-r,q[2]-r,q[1]+r,q[2]+r,r,r)
        end
    end
    a:draw_stop()
end
local icons={
    play='m -5 -8 l 8 0 -5 8',pause='m -6 -8 l -2 -8 -2 8 -6 8 m 2 -8 l 6 -8 6 8 2 8',
    prev='m -7 -8 l -5 -8 -5 8 -7 8 m 7 -8 l -4 0 7 8',
    next='m 7 -8 l 5 -8 5 8 7 8 m -7 -8 l 4 0 -7 8',
    list='m -9 -6 l 2 -6 2 -4 -9 -4 m -9 -1 l 2 -1 2 1 -9 1 m -9 4 l 7 4 7 6 -9 6 m 5 -7 l 10 -3 5 1',
    volume='m -9 -3 l -5 -3 0 -8 0 8 -5 3 -9 3',
    close='m -6 -7 l 0 -1 6 -7 7 -6 1 0 7 6 6 7 0 1 -6 7 -7 6 -1 0 -7 -6',
    min='m -7 0 l 7 0 7 1.4 -7 1.4',
    max='m -6 -6 l 6 -6 6 6 -6 6 m -4.5 -4.5 l -4.5 4.5 4.5 4.5 4.5 -4.5',
    restore='m -7 -3 l 3 -3 3 7 -7 7 m -5.5 -1.5 l -5.5 5.5 1.5 5.5 1.5 -1.5 m -3 -7 l 7 -7 7 3 5.5 3 5.5 -5.5 -3 -5.5',
    folder='m -9 -6 l -2 -6 0 -4 9 -4 9 7 -9 7 m -7.5 -4.5 l -7.5 5.5 7.5 5.5 7.5 -2.5 -1 -2.5 -3 -4.5',
    loop='m -7 -4 b -7 -8 7 -8 7 -4 l 4 -4 8 0 11 -4 9 -4 b 9 -11 -9 -11 -9 -4 m 7 4 b 7 8 -7 8 -7 4 l -4 4 -8 0 -11 4 -9 4 b -9 11 9 11 9 4',
    note='m -1 -8 l 7 -10 7 3 5 3 5 -6 1 -5 1 7 -1 7',
}
local function icon(a,x,y,size,name,c)
    if name=='fullscreen' then
        for _,dx in ipairs({-1,1}) do for _,dy in ipairs({-1,1}) do
            stroke(a,{{x+dx*size*.16,y+dy*size*.42},{x+dx*size*.42,y+dy*size*.42},{x+dx*size*.42,y+dy*size*.16}},size*.065,c)
        end end
        return
    elseif name=='volume' then
        local function p(xx,yy) return {x+xx*size,y+yy*size} end
        stroke(a,{p(-.40,-.19),p(-.19,-.19),p(.08,-.39),p(.08,.39),p(-.19,.19),p(-.40,.19),p(-.40,-.19)},size*.065,c)
        if viewprop('mute') or viewprop('volume',0)==0 then
            stroke(a,{p(.26,-.13),p(.49,.13)},size*.06,c);stroke(a,{p(.49,-.13),p(.26,.13)},size*.06,c)
        else
            local radii=viewprop('volume',0)>50 and {.27,.43} or {.27}
            for _,r in ipairs(radii) do
                local points={}
                for i=0,14 do local t=-.85+i/14*1.7;points[#points+1]=p(.12+r*math.cos(t),r*math.sin(t)) end
                stroke(a,points,size*.06,c)
            end
        end
        return
    elseif name=='loop' then
        playback_icons.draw(a,x,y,size,c);return
    elseif name=='list' then
        for _,row in ipairs({-.30,.02,.34}) do stroke(a,{{x+(row<0 and -.04 or -.43)*size,y+row*size},{x+.43*size,y+row*size}},size*.055,c) end
        a:new_event();a:pos(0,0);a:an(7);a:append('{\\bord0\\shad0\\1c&H'..c..'&}');a:draw_start()
        a:move_to(x-.43*size,y-.43*size);a:line_to(x-.24*size,y-.30*size);a:line_to(x-.43*size,y-.17*size);a:draw_stop();return
    end
    if name=='info' then
        circle(a,x,y,size*.40,c,0,size*.33);circle(a,x,y-size*.16,size*.045,c)
        rect(a,x-size*.04,y-size*.025,size*.08,size*.24,c);return
    end
    a:new_event();a:pos(x,y);a:an(7);a:append(string.format('{\\bord0\\shad0\\1c&H%s&\\fscx%g\\fscy%g\\p1}',c or WHITE,size/20*100,size/20*100))
    a:append(icons[name] or icons.note);a:append('{\\p0}')
    if name=='volume' then
        if viewprop('mute') then rect(a,x+size*.18,y-size*.04,size*.3,size*.08,c)
        else
            for _,r in ipairs({.27,.45}) do
                a:new_event();a:pos(x,y);a:an(7);a:append(string.format('{\\bord%g\\shad0\\1a&HFF&\\3c&H%s&\\p1}',size*.055,c))
                a:append(string.format('m %g %g b %g %g %g %g %g %g',size*.16,-size*r,size*(r+.17),-size*r*.65,size*(r+.17),size*r*.65,size*.16,size*r));a:append('{\\p0}')
            end
        end
    elseif name=='note' then circle(a,x-size*.14,y+size*.33,size*.18,c);circle(a,x+size*.25,y+size*.12,size*.16,c) end
end
local function add(name,x,y,w,h,fn,data)
    local b={name=name,x=x,y=y,w=w,h=h,fn=fn,data=data};regions[#regions+1]=b;return b
end
local function hit()
    for i=#regions,1,-1 do if inside(mouse.x,mouse.y,regions[i]) then return regions[i] end end
end
local function same_control(a,b)
    return a and b and a.name==b.name and a.x==b.x and a.y==b.y
end
local function state(b)
    if not b or viewprop('user-data/viewer/context-menu-open',false) then return 'default' end
    if pressed and pressed.name==b.name and math.abs(pressed.x-b.x)<1 and math.abs(pressed.y-b.y)<1 then return 'pressed' end
    if eq_open and not b.name:match('^eq%-') then return 'default' end
    return mouse.hover and same_control(hover_target,b) and inside(mouse.x,mouse.y,b) and 'hover' or 'default'
end
-- Hit areas may be larger than their artwork. Only a caller supplying the
-- actual surface radius opts into a background; glyphs use color feedback.
local function feedback(a,b,light,radius)
    local v=state(b)
    if radius and v~='default' then rect(a,b.x,b.y,b.w,b.h,light and '000000' or 'FFFFFF',v=='pressed' and 215 or 239,radius) end
    return v
end
local function thumb(a,b,x,y,r,s,light)
    local v=state(b)
    if v~='default' then circle(a,x,y,r+4*s,light and RED or WHITE,v=='pressed' and 190 or 218) end
    if light then circle(a,x+s,y+s,r,'DAD8D5',40) end
    circle(a,x,y,v=='pressed' and r*.9 or r,v=='pressed' and 'E9E9E9' or 'FFFFFF')
end
local function button(a,name,x,y,size,fn,s,chosen)
    local radius=math.min(17*s,(layout.w or 10000)*.032)
    local b=add(name,x-radius,y-18*s,radius*2,36*s,fn)
    local v=state(b)
    if name=='play' or name=='pause' then
        if v~='default' then circle(a,x,y,20*s,'FFFFFF',v=='pressed' and 211 or 235) end
    else feedback(a,b,false) end
    local c=chosen and RED or v=='pressed' and 'D0D0D0' or v=='hover' and 'FFFFFF' or 'ADADAD'
    icon(a,x,y,size*(v=='pressed' and .92 or 1),name,c)
    return b
end
local function clipped(value,size,width)
    size=style.font(size,layout.s or 1)
    width=math.floor(width+.5)
    local key=value..':'..size..':'..width
    if text_cache[key] then return text_cache[key] end
    if selection.width(value,size)<=width then text_cache[key]=value;return value end
    local out={};for c in value:gmatch('[%z\1-\127\194-\244][\128-\191]*') do out[#out+1]=c end
    while #out>0 and selection.width(table.concat(out)..'…',size)>width do table.remove(out) end
    local v=table.concat(out)..'…';text_cache[key]=v;return v
end
local function copy()
    if drawer=='info' and selection.selected() then selection.copy() else mp.commandv('script-message-to','viewer_clipboard','copy-file') end
end
local function sync_search()
    local value=search_edit.read()
    if value==nil or value==query then return end
    query=value;scroll=0;scrolling.pane:reset(0)
    scrolling.entries=nil;scrolling.reveal=false;dirty=true
end
focus_search=function(value,click_x)
    if value==search_focus then return end
    if value then search_edit.begin(click_x)
    else sync_search();search_edit.hide() end
    search_focus=value
    search_active:to(value and 1 or 0)
    dirty=true
end
mp.register_script_message('search-edit',function(event)
    if not search_focus then return end
    if event=='change' then sync_search()
    elseif event=='blur' and not search_edit.focused() then focus_search(false) end
end)
open_drawer=function(kind)
    if target==kind then target=nil else target=kind end
    focus_search(false);eq_open=false;qualityview.close()
    if target=='playlist' then query='';scrolling.entries=nil;scrolling.reveal=true end
    if target=='info' then
        sections=details.read(item)
        spectrum.set(item,art.release_image)
        spectrum.ensure(mp.get_property_number('time-pos',0),function() dynamic_dirty=true end,art.release_image)
    else
        spectrum.stop()
    end
    dirty=true
end
local function toggle_eq()
    eq_open=not eq_open;eqview.dropdown=nil;qualityview.close()
    if eq_open then target=nil;focus_search(false);spectrum.stop() end
    dirty=true
end
local function select_entry(entry)
    for i,p in ipairs(mp.get_property_native('playlist') or {}) do
        if library.path(p.filename)==entry.path then mp.set_property_number('playlist-pos',i-1);return end
    end
    mp.commandv('loadfile',entry.path,'replace')
end
local function adjacent(delta)
    for i,q in ipairs(queue) do if q.path==item.path then
        if #queue>1 then select_entry(queue[(i-1+delta)%#queue+1]) end
        return
    end end
    mp.commandv('script-message-to','viewer_playback','adjacent',delta)
end
rebuild_queue=function()
    if not active then return end
    queue={};scrolling.entries=nil;local epoch=library.epoch
    audio_list_generation=audio_list_generation+1;local generation=audio_list_generation
    for _,p in ipairs(mp.get_property_native('playlist') or {}) do
        local path=library.path(p.filename)
        local entry={path=path,title=p.title or select(2,utils.split_path(path)):gsub('%.[^.]+$',''),artist='正在读取…',duration=0}
        queue[#queue+1]=entry
        library.probe(path,function(found)
            if not active or library.epoch~=epoch or generation~=audio_list_generation then return end
            if found and found.mode=='audio' then
                for k,v in pairs(found) do entry[k]=v end;entry.source=found;scrolling.entries=nil
                if path==item.path then
                    item=found;sections=details.read(item);refresh_quality()
                    lyrics();if lyric_auto then lyrics_on=#lyric_lines>0 end
                    library.asset(item,'art',function() dirty=true end)
                    if target=='info' then spectrum.set(item,art.release_image) end
                end
            elseif found then
                -- Discovery owns filtering. Presentation must not mutate a
                -- user-created mixed playlist after asynchronous probing.
                entry.title=found.title or entry.title;entry.duration=found.duration or 0
                entry.artist=found.mode=='image' and '图像' or '视频'
            else entry.artist='未标注艺术家' end
            dirty=true
        end)
    end
    dirty=true
end
lyrics=function()
    lyric_lines={};lyric_timed=false
    local content=(item.tags or {}).lyrics or (item.tags or {}).unsyncedlyrics
    if not content and not item.path:match('://') then
        local f=io.open(item.path:gsub('%.[^./\\]+$','')..'.lrc','rb')
        if f then content=f:read(1024*1024);f:close() end
    end
    lyric_lines,lyric_timed=lyric_parser.parse(content)
end
local function volume(y)
    local b=layout.volume;if not b then return end
    mp.set_property_number('volume',math.floor(clamp((b.bottom-y)/(b.bottom-b.top),0,1)*100+.5));mp.set_property_native('mute',false)
    volume_until=mp.get_time()+1.5;dirty=true
end
local function seek(x)
    local duration=mp.get_property_number('duration',0)
    if duration>0 then mp.commandv('no-osd','seek',duration*clamp(x/layout.w,0,1),'absolute+exact') end
    dirty=true
end
local function left(e)
    mouse=mp.get_property_native('mouse-pos') or mouse
    if e.event=='down' or e.event=='press' then
        local b=hit();pressed=b
        -- Blur the search field on any click outside it. The query is the
        -- playlist filter state, so keep it when editing focus ends.
        if search_focus and (not b or b.name~='search') then focus_search(false) end
        if b and (b.name=='row' or b.name=='reveal') then scrolling.pane:reset(scroll) end
        if b and b.name:match('^eq%-') then scrolling.eq:reset(eqview.scroll) end
        if qualityview.opened and (not b or b.name~='quality' and b.name~='quality-panel') then qualityview.close() end
        if b and b.name=='seek' then seek(mouse.x)
        elseif b and b.name=='eq-slider' then eqview.adjust(b.data,mouse.x,mouse.y)
        elseif b and b.name=='volume-slider' then volume(mouse.y)
        elseif b and b.name=='info-body' then
            scrolling.pane:reset(scroll)
            selection.down(mouse.x,mouse.y)
            b.link=selection.link_at(mouse.x,mouse.y);b.startx=mouse.x;b.starty=mouse.y;b.moved=false
        elseif b and b.name=='title' then window.drag()
        elseif eq_open and (not b or not b.name:match('^eq%-')) then eq_open=false;pressed=nil
        elseif not b and drawer then target=nil;focus_search(false);spectrum.stop()
        elseif not b then focus_search(false);eq_open=false end
        if e.event=='press' then if b and b.fn then b.fn() end;pressed=nil end
    elseif e.event=='up' then
        if pressed and pressed.name=='seek' then seek(mouse.x)
        elseif pressed and pressed.name=='volume-slider' then volume(mouse.y)
        elseif pressed and pressed.name=='eq-slider' then eqview.adjust(pressed.data,mouse.x,mouse.y)
        elseif pressed and pressed.name=='info-body' then
            selection.up(mouse.x,mouse.y)
            local s=layout.s or 1
            if not e.canceled and pressed.link and not pressed.moved
                and math.abs(mouse.x-pressed.startx)<=4*s and math.abs(mouse.y-pressed.starty)<=4*s
                and selection.link_at(mouse.x,mouse.y)==pressed.link then
                selection.clear();library.reveal(pressed.link)
            end
        elseif pressed and pressed.fn and not e.canceled and inside(mouse.x,mouse.y,pressed) then pressed.fn() end
        pressed=nil
    end
    dirty=true;dynamic_dirty=true
end
local function wheel(amount)
    if not active then return end
    mouse=mp.get_property_native('mouse-pos') or mouse
    local b=hit()
    if b and b.name=='speed' then
        step_speed(amount>0 and 1 or amount<0 and -1 or 0)
        audio_speed=mp.get_property_number('speed',1)
        dirty=true;return
    end
    if layout.spectrum and inside(mouse.x,mouse.y,layout.spectrum) then
        spectrum.zoom(amount>0 and -1 or 1);dirty=true;dynamic_dirty=true;return
    end
    if eq_open then
        scrolling.eq:limit(0,eqview.maxscroll);scrolling.eq:by(-amount*12*layout.s);eqview.dropdown=nil
    elseif drawer and layout.pane and inside(mouse.x,mouse.y,layout.pane) then
        scrolling.pane:limit(0,layout.scroll_max or 0);scrolling.pane:by(-amount*10*layout.s)
    elseif lyrics_on and layout.lyrics and inside(mouse.x,mouse.y,layout.lyrics) then
        scrolling.lyrics:limit(0,math.max(0,#lyric_lines-1));scrolling.lyrics:by(-amount*.6);lyric_hold=mp.get_time()+4
    else mp.set_property_number('volume',clamp(mp.get_property_number('volume',0)+amount,0,100));volume_until=mp.get_time()+1.6 end
    dirty=true
end
local info_button_area=window.left_button_area('console-audio-info',left)
bind=function()
    local menu_open=mp.get_property_native('user-data/viewer/context-menu-open',false)
    local console_open=mp.get_property_native('user-data/mpv/console/open',false)
    local modal=menu_open or console_open
    local b=active and console_open and not menu_open and layout.info_button
    if b and mp.get_property_native('user-data/mpv/console/command-input',false) then
        info_button_area(b.x,b.y,b.w,b.h)
    else info_button_area() end
    local function chrome(b)
        return b and (b.name=='close' or b.name=='min' or b.name=='max' or b.name=='restore')
    end
    local console_chrome=console_open and not menu_open
        and ((mouse.hover and chrome(hit())) or chrome(pressed))
    local enable=active and (not modal and 'full' or console_chrome and 'chrome') or false
    if enable==bound then return end
    bound=enable
    for _,n in ipairs({'left','double','copy','prev','next','search','right','pause'}) do mp.remove_key_binding('audio-'..n) end
    if enable then
        mp.add_forced_key_binding('MBTN_LEFT','audio-left',function(e)
            left(e)
            if enable=='chrome' then bind() end
        end,{complex=true})
        if enable=='chrome' then return end
        mp.add_forced_key_binding('SPACE','audio-pause',function() mp.commandv('no-osd','cycle','pause') end)
        mp.add_forced_key_binding('MBTN_RIGHT','audio-right',function()
            mouse=mp.get_property_native('mouse-pos') or mouse;local b=hit()
            if b and b.name=='speed' then audio_speed=1;mp.set_property_number('speed',1);dirty=true
            else mp.commandv('script-message-to','viewer_menu','toggle') end
        end)
        mp.add_forced_key_binding('MBTN_LEFT_DBL','audio-double',function() if mouse.y<layout.top then window.toggle_size() end end)
        mp.add_forced_key_binding('Ctrl+c','audio-copy',copy)
        mp.add_forced_key_binding('LEFT','audio-prev',function() mp.commandv('no-osd','seek',-5,'relative+exact') end,{repeatable=true})
        mp.add_forced_key_binding('RIGHT','audio-next',function() mp.commandv('no-osd','seek',5,'relative+exact') end,{repeatable=true})
        mp.add_forced_key_binding('Ctrl+f','audio-search',function() if target~='playlist' then open_drawer('playlist') end;focus_search(true) end)
    else focus_search(false) end
end
local function info_draw(a,p,s)
    local chart=spectrum.layout.bounds(p,s)
    local clip={x=p.x+22*s,y=p.y+51*s,w=p.w-44*s,h=math.max(0,chart.content_bottom-p.y-51*s)}
    layout.info_clip=clip
    local hovered=mouse.hover and selection.link_at(mouse.x,mouse.y)
    selection.begin(clip)
    local y=clip.y+9*s-scroll
    local function label(a,x,yy,fs,v,align,_,__,c,b) text(a,x,yy,fs,v,c,align,b) end
    local function line(x,yy,fs,v,c,link)
        if link then c=hovered==link and 'B06A16' or 'A75B12' end
        selection.text(a,x,yy,style.font(fs,s),v,c,label,rect,link)
    end
    local function wrap(v,fs,w)
        local lines,current={},''
        for ch in tostring(v):gmatch('[%z\1-\127\194-\244][\128-\191]*') do
            if ch=='\n' or selection.width(current..ch,fs)>w then lines[#lines+1]=current;current=ch=='\n' and '' or ch else current=current..ch end
        end
        lines[#lines+1]=current;return lines
    end
    for _,sec in ipairs(sections) do
        line(clip.x,y,20*s,sec.title,'424242');y=y+33*s
        local i=1
        while i<=#sec.rows do
            local row=sec.rows[i];local nextrow=sec.rows[i+1]
            local cw=(clip.w-18*s)/2
            local pair=nextrow and selection.width(row.value,20*s)<cw and selection.width(nextrow.value,20*s)<cw
            if pair then
                for n,r in ipairs({row,nextrow}) do
                    local x=clip.x+(n-1)*(cw+18*s)
                    line(x,y,16*s,r.key,'666666');line(x,y+22*s,20*s,r.value,'343434',r.link)
                end
                y=y+55*s;i=i+2
            else
                line(clip.x,y,16*s,row.key,'666666');y=y+22*s
                for _,v in ipairs(wrap(row.value,20*s,clip.w)) do line(clip.x,y,20*s,v,'343434',row.link);y=y+26*s end
                y=y+14*s;i=i+1
            end
        end
        y=y+8*s
    end
    info_height=y-(clip.y-scroll)
    layout.scroll_max=math.max(0,info_height-clip.h);scrolling.pane:limit(0,layout.scroll_max);scroll=scrolling.pane.value
    add('info-body',clip.x,clip.y,clip.w,clip.h)
    style.scroll(a,{x=p.x,y=clip.y,w=p.w,h=clip.h,card={x=p.x,y=p.y,w=p.w,h=p.h,r=11*s}},scroll,layout.scroll_max,s)
end
local function playlist_draw(a,p,s)
    local art_ms=0;local text_ms=0
    local sx,sy=p.x+20*s,p.y+58*s
    local search=add('search',sx,sy,p.w-40*s,33*s,function() focus_search(true,mouse.x) end)
    local hover=search_hover.value
    local focused=search_active.value
    rect(a,sx,sy,search.w,search.h,'EFEFEF',0,7*s)
    if hover>0 then rect(a,sx,sy,search.w,search.h,'FFFFFF',math.floor(255-210*hover),7*s) end
    if focused>0 then
        local edge=math.max(1,1.5*s)
        rect(a,sx,sy,search.w,search.h,RED,math.floor(255-190*focused),7*s)
        rect(a,sx+edge,sy+edge,search.w-2*edge,search.h-2*edge,'FFFFFF',0,math.max(0,7*s-edge))
    end
    if search_focus then
        local font=style.font(14*s,s)
        if not search_edit.place(native.handle(),sx+12*s,sy+16*s-font/2,
                search.w-24*s,font+1,font,query) then focus_search(false) end
    end
    if not search_focus then
        text(a,sx+12*s,sy+16*s,14*s,query~='' and query or '搜索歌曲、艺术家',
            query~='' and '434343' or '7B7B7B',4,{x=sx+10*s,y=sy,w=p.w-60*s,h=33*s})
    end
    if not scrolling.entries then
        local entries={}
        for _,q in ipairs(queue) do if query=='' or (q.title..' '..q.artist):lower():find(query:lower(),1,true) then entries[#entries+1]=q end end
        scrolling.entries=entries
    end
    local entries=scrolling.entries
    -- No fixed bottom padding: content and its overflow cue terminate at the
    -- actual card edge. The horizontal gutter exceeds the 11s corner radius,
    -- keeping rows, native artwork and hit regions inside the rounded card.
    local clip={x=p.x+12*s,y=sy+44*s,w=p.w-24*s,h=math.max(0,p.y+p.h-(sy+44*s))}
    rect(a,p.x,clip.y,p.w,math.max(1,.6*s),'D2D2D2',55)
    local rh=77*s;layout.scroll_max=math.max(0,#entries*rh-clip.h)
    scrolling.pane:limit(0,layout.scroll_max)
    if scrolling.reveal then
        for i,q in ipairs(entries) do if q.path==item.path then
            scrolling.pane:reset(clamp((i-.5)*rh-clip.h/2,0,layout.scroll_max));break
        end end
        scrolling.reveal=false
    end
    scroll=scrolling.pane.value
    layout.playlist_clip=clip;layout.playlist_row=rh
    -- Only the artwork column needs a bitmap, not the transparent whole pane.
    art.begin_playlist(clip.x,clip.y,math.min(clip.w,73*s),clip.h)
    local slot=0
    for i=math.max(1,math.floor(scroll/rh)+1),math.min(#entries,math.ceil((scroll+clip.h)/rh)) do
        local q=entries[i]
        local y=clip.y+(i-1)*rh-scroll
        if y+rh>clip.y and y<clip.y+clip.h then
            slot=slot+1
            local row_start=#a.text
            local selected=q.path==item.path
            local b={x=clip.x,y=y,w=clip.w,h=rh}
            local hover=mouse.hover and inside(mouse.x,mouse.y,b)
            if hover then rect(a,b.x,b.y,b.w,b.h,'EAEAEA',0,4*s) end
            if pressed and pressed.name=='row' and math.abs(pressed.y-y)<1 then rect(a,b.x,b.y,b.w,b.h,'DCDCDC',0,4*s) end
            local cx,cy=b.x+9*s,y+11*s;local sz=55*s
            -- A small vinyl glyph remains crisp for untagged local recordings.
            rect(a,cx,cy,sz,sz,selected and 'E3E3F7' or 'E5E5E5',0,4*s)
            circle(a,cx+sz/2,cy+sz/2,sz*.32,selected and RED or '999999');circle(a,cx+sz/2,cy+sz/2,sz*.08,'EEEEEE')
            if selected or hover then icon(a,cx+sz/2,cy+sz/2,17*s,selected and not viewprop('pause') and 'pause' or 'play','FFFFFF') end
            local art_start=mp.get_time()
            if q.art then art.draw(50+slot,q.art,cx,cy,sz,sz,0,false,nil,nil,clip,(selected or hover) and (selected and not viewprop('pause') and 'pause' or 'play') or nil)
            elseif q.cover~=nil and q.source then library.asset(q.source,'art',function(path) q.art=path;dirty=true end) end
            art_ms=art_ms+(mp.get_time()-art_start)*1000;local text_start=mp.get_time()
            local tx=cx+sz+12*s;local available=p.x+p.w-80*s-tx
            local title=q.title
            if query~='' and #entries==1 then
                local first=title:lower():find(query:lower(),1,true)
                if first then title=title:sub(first) end
            end
            text(a,tx,y+26*s,22*s,clipped(title,22*s,math.max(40*s,available)),selected and RED or hover and '202020' or '4E4A43')
            text(a,tx,y+54*s,17*s,clipped(q.artist,17*s,math.max(40*s,available)),selected and RED or '96918A')
            if hover then
                add('row',b.x,b.y,b.w,b.h,function() if selected then mp.commandv('no-osd','cycle','pause') else select_entry(q) end end)
                local v=state(add('reveal',p.x+p.w-60*s,y,48*s,rh,function() library.reveal(q.path) end))
                icon(a,p.x+p.w-36*s,y+rh/2,20*s,'folder',v=='hover' and '50483E' or v=='pressed' and '302820' or '847B70')
            else
                text(a,p.x+p.w-22*s,y+rh/2,16*s,time(q.duration),'A4A09A',6)
                add('row',b.x,b.y,b.w,b.h,function() if selected then mp.commandv('no-osd','cycle','pause') else select_entry(q) end end)
            end
            local row_data=a.text:sub(row_start+1)
            local clip_tag=string.format('{\\clip(%g,%g,%g,%g)',clip.x,clip.y,clip.x+clip.w,clip.y+clip.h)
            a.text=a.text:sub(1,row_start)..row_data:gsub('{',function() return clip_tag end)
            for _,b in ipairs(regions) do
                if b.name=='row' or b.name=='reveal' then local bottom=math.min(b.y+b.h,clip.y+clip.h);b.y=math.max(b.y,clip.y);b.h=math.max(0,bottom-b.y) end
            end
            text_ms=text_ms+(mp.get_time()-text_start)*1000
        end
    end
    art.end_playlist({top=scroll>0,bottom=scroll<layout.scroll_max-.5,depth=18*s})
    style.scroll(a,{x=p.x,y=clip.y,w=p.w,h=clip.h,card={x=p.x,y=p.y,w=p.w,h=p.h,r=11*s}},scroll,layout.scroll_max,s)
    if #entries==0 then text(a,p.x+p.w/2,clip.y+50*s,16*s,'没有匹配的歌曲','999999',5) end
    text(a,p.x+110*s,p.y+29*s,13*s,tostring(#queue),'999999')
    perf.playlist_art_ms=art_ms;perf.playlist_text_ms=text_ms
end
local function update_overlay(layer,a,w,h)
    if layer.data~=a.text or layer.res_x~=w or layer.res_y~=h then
        layer.res_x=w;layer.res_y=h;layer.data=a.text;art.overlay(layer);return true
    end
end
local function draw_motion(now)
    local g=scene_record;if not g then return end
    local a=assdraw.ass_new();local cx,cy,r,s=g.x,g.y,g.r,g.s;local cover=r*.66
    if not item.art then
        circle(a,cx,cy,cover,'3E3EFF');circle(a,cx,cy,cover*.91,'3434DB',0,cover*.905)
        -- An asymmetric printed label makes the fallback vinyl visibly rotate.
        a:new_event();a:pos(cx,cy);a:an(5)
        a:append(string.format('{\\fnSegoe UI\\fs%g\\bord0\\shad0\\1c&HE6E6FF&\\frz%g}',style.font(14*s,s),-angle))
        a:append('SIDE A\\N\\N\\N33⅓ RPM')
        circle(a,cx,cy,10*s,'292929');circle(a,cx,cy,6*s,'181818');circle(a,cx-2*s,cy-2*s,2*s,'444444')
    end
    circle(a,cx,cy,2*s,'DCDCDC')
    layout.arm=record.arm(a,cx,cy,r,s,{circle=circle,stroke=stroke})
    if update_overlay(motion,a,layout.w,layout.h) then perf.motion=perf.motion+1 end
end
local function draw_seek(now)
    if not scene_record then return end
    if eq_open then seekbar:remove();seekbar.data='';art.hide(46);return end
    local a=assdraw.ass_new();local w,h,s,base=layout.w,layout.h,layout.s,layout.base
    local duration=viewprop('duration',0);local pos=media_time(now)
    local dragging=pressed and pressed.name=='seek'
    local hovered_region=hit()
    local hovered=mouse.hover and hovered_region and hovered_region.name=='seek'
    local interactive=dragging or hovered
    local fraction=duration>0 and clamp(pos/duration,0,1) or 0
    local x=w*fraction;local thickness=interactive and 5*s or 3.5*s
    art.progress(w,base,thickness,fraction,theme.accent,s,interactive,dragging)
    if interactive then
        local hoverx=clamp(mouse.x,0,w);local value=time(duration*hoverx/w)..' / '..time(duration)
        local bw=selection.width(value,16*s)+30*s;local bx=clamp(hoverx-bw/2,6*s,w-bw-6*s)
        rect(a,bx,base-43*s,bw,30*s,'000000',0,15*s)
        local start=#a.text;text(a,bx+bw/2,base-28*s,14*s,value,'FFFFFF',5)
        a.text=a.text:sub(1,start)..a.text:sub(start+1):gsub('\\fs','\\b600\\fs')
    end
    if update_overlay(seekbar,a,w,h) then perf.seek=perf.seek+1 end
    layout.seek={x=x,y=base,height=thickness,bubble=interactive,position=pos,duration=duration}
end
local function draw_controls(a,w,h,s,bottom)
    add('title',0,0,w,layout.top)
    layout.info_button=button(a,'info',48*s,38*s,21*s,function() open_drawer('info') end,s,target=='info')
    button(a,'min',w-110*s,38*s,18*s,function() mp.set_property_native('window-minimized',true) end,s)
    button(a,viewprop('window-maximized') and 'restore' or 'max',w-74*s,38*s,18*s,window.toggle_size,s)
    button(a,'close',w-38*s,38*s,18*s,function() mp.commandv('quit') end,s)
    button(a,'fullscreen',w-146*s,38*s,18*s,function() mp.commandv('no-osd','cycle','fullscreen') end,s)
    if mp.get_property_native('user-data/viewer/update',{}).status=='available' and w>320*s then
        local b=add('update',w-254*s,20*s,82*s,36*s,function() mp.commandv('script-message-to','viewer_update','install') end)
        feedback(a,b,false)
        update_icon.draw(a,w-229*s,38*s,20*s,'E8C98C')
        text(a,w-203*s,38*s,18*s,'更新','E8C98C',5)
    end
    local base=h-bottom;local inset=40*s;layout.base=base;rect(a,0,base,w,bottom,theme.footer)
    add('seek',0,base-8*s,w,18*s)
    local by=base+bottom*.55;local compact=w<760*s
    local center=compact and w*.34 or w/2
    if not compact then
        text(a,inset,base+30*s,19*s,clipped(item.title or '',19*s,w*.23),WHITE)
        text(a,inset,base+56*s,16*s,clipped(item.artist or '',16*s,w*.23),MUTED)
    end
    local gap=compact and math.min(39*s,w*.10) or 52*s
    button(a,'loop',center-gap*1.85,by,24*s,function() playback.cycle();dirty=true end,s)
    button(a,'prev',center-gap,by,20*s,function() adjacent(-1) end,s)
    circle(a,center,by,compact and math.min(20*s,gap*.45) or 20*s,'FFFFFF',238)
    button(a,viewprop('pause') and 'play' or 'pause',center,by,23*s,function() mp.commandv('no-osd','cycle','pause') end,s)
    button(a,'next',center+gap,by,20*s,function() adjacent(1) end,s)
    button(a,'list',center+gap*1.85,by,22*s,function() open_drawer('playlist') end,s,target=='playlist')
    local speed_size=20*s
    local right=w-inset+2*s
    -- Reserve the other controls before choosing the speed label. Its right
    -- neighbor is the footer inset; the volume hitbox sets its left boundary.
    local radius=math.min(17*s,w*.032)
    local list_right=center+gap*1.85+radius
    local fixed=(20.5+24)*s
    if w>900*s then
        fixed=fixed+(27+24+20+48)*s+selection.width('均衡器',16*s)+selection.width(quality_label,16*s)
    end
    local budget=math.max(0,right-list_right-fixed-12*s)
    local speed_label=rate_label(viewprop('speed',1),'','×',budget,selection.width,speed_size)
    local speed_width=selection.width(speed_label,speed_size)
    local edge=right;layout.footer_controls={} -- right-to-left, starting with speed
    local function place(name,width)
        local x=edge-width
        layout.footer_controls[#layout.footer_controls+1]={name=name,x=x,w=width}
        edge=x-24*s
        return x+width/2
    end
    local speed_center=place('speed',speed_width)
    -- Fit the hit area to the label, with equal padding on both sides. Keep
    -- its visible right inset while centering every value in its own control.
    local speed_region=add('speed',speed_center-speed_width/2-6*s,by-18*s,speed_width+12*s,36*s,function() audio_speed=viewprop('speed',1)+1;mp.set_property_number('speed',audio_speed) end)
    local speed_state=state(speed_region)
    text(a,speed_center,by,speed_size,speed_label,speed_state=='hover' and WHITE or speed_state=='pressed' and 'D0D0D0' or MUTED,5)
    layout.speed_label={text=speed_label,text_budget=budget,value=viewprop('speed',1),x=speed_center,y=by,size=speed_size,width=speed_width}
    local volume_center=place('volume',20.5*s)
    layout.volume_button={x=volume_center,y=by}
    button(a,'volume',volume_center-1.5*s,by,20*s,function() mp.commandv('no-osd','cycle','mute');volume_until=mp.get_time()+1.5 end,s)
    if w>900*s then
        local lyrics_center=place('lyrics',27*s)
        local b=add('lyrics',lyrics_center-17*s,by-18*s,34*s,36*s,function() lyrics_on=not lyrics_on;lyric_auto=false;if lyrics_on then lyrics() end end)
        local v=feedback(a,b,false)
        lyrics_icons.draw(a,lyrics_center,by,28*s,lyrics_on,(lyrics_on or v=='hover') and WHITE or v=='pressed' and 'D0D0D0' or MUTED,theme.footer)
        for _,b in ipairs({{name='eq',value='均衡器',fn=toggle_eq},{name='quality',value=quality_label,fn=function() refresh_quality();qualityview.toggle();eq_open=false;target=nil;focus_search(false);spectrum.stop() end}}) do
            local width=selection.width(b.value,16*s)+10*s
            b.x=place(b.name,width)
            local region=add(b.name,b.x-width/2-3*s,by-18*s,width+6*s,36*s,b.fn)
            if b.name=='quality' then qualityview.anchor=region end
            local v=state(region);local c=v=='hover' and WHITE or v=='pressed' and 'D0D0D0' or MUTED
            rect(a,b.x-width/2,by-9*s,width,18*s,c,0,3*s);rect(a,b.x-width/2+s,by-8*s,width-2*s,16*s,theme.footer,0,2*s)
            if v~='default' then rect(a,b.x-width/2+s,by-8*s,width-2*s,16*s,WHITE,v=='pressed' and 210 or 235,2*s) end
            text(a,b.x,by,14*s,b.value,c,5)
        end
    end
end
local function draw_popups(a,w,h,s,top,bottom,base)
    if eq_open then
        eqview.draw(a,w,h,s,{rect=rect,text=text,circle=circle,thumb=thumb,add=add,icon=icon,toast=toast,close=toggle_eq,mouse=mouse,inside=inside,state=state,feedback=feedback,style=style})
        if item.art then art.draw(41,item.art,cover_geometry.x,cover_geometry.y,cover_geometry.w,cover_geometry.h,angle,true,cover_geometry.right,eqview.bounds,cover_geometry.clip) end
    end
    if not eq_open and (mp.get_time()<volume_until or pressed and pressed.name=='volume-slider') then
        local anchor=layout.volume_button
        local vh=math.min(160*s,h-top-bottom-15*s);local vx,vy=anchor.x-23*s,anchor.y-26*s-vh
        local bubble='383531'
        rect(a,vx,vy,46*s,vh,bubble,0,8*s)
        a:new_event();a:pos(0,0);a:an(7);a:append('{\\bord0\\shad0\\1c&H'..bubble..'&}');a:draw_start()
        a:move_to(vx+14*s,vy+vh-s);a:line_to(vx+23*s,vy+vh+7*s);a:line_to(vx+32*s,vy+vh-s);a:draw_stop()
        local vt,vb=vy+18*s,vy+vh-39*s;local vol=viewprop('mute') and 0 or viewprop('volume',0)
        local yy=vb-(vb-vt)*clamp(vol/100,0,1)
        add('volume-shell',vx,vy,46*s,vh)
        local slider=add('volume-slider',vx+10*s,vt-10*s,26*s,vb-vt+20*s)
        rect(a,vx+20*s,vt,6*s,vb-vt,'514E54',0,3*s);rect(a,vx+20*s,yy,6*s,vb-yy,RED,0,3*s)
        thumb(a,slider,vx+23*s,yy,6.5*s,s,false)
        text(a,vx+23*s,vy+vh-18*s,14*s,math.floor(vol+.5)..'%',WHITE,5)
        layout.volume={top=vt,bottom=vb,thumb={x=vx+23*s,y=yy,r=6.5*s},shell={x=vx,y=vy,w=46*s,h=vh},anchor=anchor,tip={x=anchor.x,y=vy+vh+7*s}}
    end
    qualityview.place(w,base,s)
    qualityview.draw(a,s,{rect=rect,text=text,add=add,style=style})
end
local function draw_tooltip(a,w,h,s,blocks)
    local hovered=mouse.hover and hit()
    if hovered and not viewprop('user-data/viewer/context-menu-open',false) then
        local labels={play='暂停中',pause='播放中',prev='上一首',next='下一首',list='播放列表',loop=playback.name(),
            speed=layout.speed_label and layout.speed_label.text:gsub('×$',' 倍速播放'),lyrics=lyrics_on and '歌词显示中' or '歌词已隐藏',
            eq='均衡器',quality='音频质量：'..quality_label,info='音频信息',fullscreen='全屏',close='关闭窗口',min='最小化',max='最大化',restore='还原窗口'}
        local value=labels[hovered.name]
        if value then
            local rate=hovered.name=='speed' and viewprop('audio-params/samplerate',0) or 0
            local badge=rate>0 and string.format('%.0f Sa/s',rate*viewprop('speed',1)) or nil
            local badge_width=badge and selection.width(badge,16*s)+18*s or 0
            local width=math.max(selection.width(value,16*s)+24*s,badge_width+16*s)
            local height=(badge and 60 or 30)*s
            local x=clamp(hovered.x+hovered.w/2-width/2,8*s,math.max(8*s,w-width-8*s))
            local y=hovered.y>height+8*s and hovered.y-height-8*s or hovered.y+hovered.h+8*s
            local center=x+width/2
            blocks[#blocks+1]={x=x-8*s,y=y-8*s,w=width+16*s,h=height+16*s}
            style.shadow(a,x,y,width,height,5*s,s,.2)
            rect(a,x,y,width,height,badge and '2C2C2C' or '252525',badge and 0 or 12,5*s)
            text(a,center,y+15*s,16*s,value,WHITE,5)
            if badge then
                rect(a,center-badge_width/2,y+29*s,badge_width,24*s,'404040',0,5*s)
                text(a,center,y+41*s,16*s,badge,WHITE,5)
            end
        end
    end
end
local function info_interaction(hovered)
    if viewprop('user-data/viewer/debug-info',false) and drawer=='info' then
        public_layout.text_runs=selection.runs;public_layout.info_clip=layout.info_clip
    end
    if viewprop('user-data/viewer/debug-info',false) then
        public_layout.eq_scroll=eqview.scroll;public_layout.eq_maxscroll=eqview.maxscroll
        public_layout.lyric_scroll=lyric_scroll
    end
    local link=mouse.hover and hovered and hovered.name=='info-body' and selection.link_at(mouse.x,mouse.y)
    local modal=viewprop('user-data/viewer/context-menu-open',false) or viewprop('user-data/mpv/console/open',false)
    if mp.get_property_native('user-data/mpv/console/open',false) then bind() end
    native.cursor(not modal and mouse.hover and hovered and hovered.name=='search' and 'text' or
        not modal and link and 'hand' or 'arrow')
end
-- Publish scene state separately to keep the render closure within LuaJIT's
-- upvalue limit as interaction and diagnostics grow.
local function finish_frame(w,h,pane,cx,cy,r,started,stages)
    perf.stages=stages
    local public_regions={}
    for _,b in ipairs(regions) do public_regions[#public_regions+1]={name=b.name,x=b.x,y=b.y,w=b.w,h=b.h} end
    perf.render_at=started;perf.renders=perf.renders+1;perf.render_ms=(mp.get_time()-started)*1000;perf.max_render_ms=math.max(perf.max_render_ms,perf.render_ms)
    public_layout={path=item.path,width=w,height=h,content_top=layout.top,content_bottom=layout.base,drawer=drawer or '',target=target or '',progress=progress,
        pane=pane or {},buttons=public_regions,queue=#queue,volume=layout.volume or {},scroll=scroll,scroll_target=scrolling.pane.target,scroll_max=layout.scroll_max,playlist_clip=layout.playlist_clip,playlist_row=layout.playlist_row,search_focused=search_focus,
        title=item.title,artist=item.artist,cover=item.art~=nil,spectrum=#spectrum.visible(media_time(mp.get_time()))>0,quality=quality_label,lyrics=lyrics_on,lyric_count=#lyric_lines,equalizer=eq_open,
        arm=layout.arm,record={x=cx,y=cy,radius=r,angle=angle},playback=playback.state(),render_ms=perf.render_ms,
        theme=theme.key,footer=theme.footer,footer_controls=layout.footer_controls,speed=viewprop('speed',1),speed_label=layout.speed_label,hover=hover_key,pressed=pressed and pressed.name or '',perf=perf,
        quality_panel={open=qualityview.opened,progress=qualityview.progress,bounds=qualityview.bounds,facts=qualityview.facts},layers={record=turntable.z,arm=motion.z,ui=overlay.z},
        spectrum_bounds=layout.spectrum or {},spectrum_window=spectrum.status(media_time(mp.get_time()))}
    local next_hover=hit()
    info_interaction(next_hover)
    mp.set_property_native('user-data/viewer/audio-layout',public_layout)
    if (hover_target or next_hover) and not same_control(hover_target,next_hover) then dirty=true end
    dynamic_dirty=true
end
render=function()
    if not active then return end
    local started=mp.get_time()
    local stages={};local stage_time=started
    local function stage(name) local now=mp.get_time();stages[name]=(now-stage_time)*1000;stage_time=now end
    local d=dimensions;if not viewport.valid(d) or viewprop('window-minimized') then return false end
    local s=clamp(viewprop('display-hidpi-scale',1),1,4)
    -- Only compact extremely small windows; display DPI drives normal sizing.
    s=math.min(s,math.max(.65,d.w/380),math.max(.65,d.h/360))
    local w,h=d.w,d.h;local top,bottom=72*s,82*s
    -- Resolve hover against the complete previous scene, not partially built
    -- hit areas: popup controls must mask the lyrics/buttons underneath them.
    hover_target=hit()
    local a=assdraw.ass_new();regions={};layout={w=w,h=h,s=s,top=top,scroll_max=0}
    local obstacles={}
    art.begin_frame(obstacles)
    local pane
    if drawer then
        local pw=math.min(460*s,w*.88)
        local eased=progress*progress*(3-2*progress)
        pane={x=drawer=='info' and -pw*(1-eased) or w-pw*eased,y=top+8*s,w=pw,h=h-top-bottom-24*s}
        layout.pane=pane
    end
    local ah=h-top-bottom
    local split=lyrics_on and w>700*s
    local r=math.max(25*s,math.min(220*s,w*(split and .157 or .151),ah*.295))
    local cx,cy=split and w*.265 or w/2,top+ah*(split and .52 or .465)
    local cover=r*.66
    local table_key=table.concat({cx,cy,r,s,w,h},':')
    if last_turntable~=table_key then
        local disc=assdraw.ass_new();record.draw(disc,cx,cy,r,s,{circle=circle,stroke=stroke})
        turntable.res_x=w;turntable.res_y=h;turntable.data=disc.text;art.overlay(turntable);last_turntable=table_key
    end
    local right=pane and drawer=='playlist' and pane.x or nil
    local clip=pane and drawer=='info' and {x=pane.x+pane.w,y=0,w=w-pane.x-pane.w,h=h} or nil
    cover_geometry={x=cx-cover,y=cy-cover,w=cover*2,h=cover*2,right=right,clip=clip}
    scene_record={x=cx,y=cy,r=r,s=s}
    if item.art then art.draw(41,item.art,cx-cover,cy-cover,cover*2,cover*2,angle,true,right,eq_open and eqview.bounds or nil,clip);last_cover_update=mp.get_time() end
    draw_motion(mp.get_time())
    stage('record')
    local ty=cy+r+55*s
    local title=clipped(item.title or '',36*s,w-70*s)
    if not split then
    text(a,cx,ty+8*s,36*s,title,WHITE,5)
    text(a,cx,ty+45*s,23*s,item.artist or '未知艺术家',MUTED,5)
    if ty+91*s<h-bottom-12*s then
        local line='暂无歌词';local pos=media_time(mp.get_time())
        for _,l in ipairs(lyric_lines) do if l.t<=pos then line=l.text else break end end
        text(a,cx,ty+91*s,25*s,clipped(line,25*s,w-70*s),'929292',5)
    end
    else
        local lx=w*.51;local lw=w*.43;local ly=top+55*s
        text(a,lx,ly,35*s,clipped(item.title or '',35*s,lw),WHITE)
        text(a,lx,ly+48*s,19*s,clipped('专辑：'..(item.album or '未知')..'    歌手：'..(item.artist or '未知')..'    来源：本地音乐',19*s,lw),'AAAAAA')
        local lc={x=lx,y=ly+100*s,w=lw,h=math.max(50*s,h-bottom-ly-104*s)};layout.lyrics=lc
        local content_start=#a.text
        if #lyric_lines==0 then text(a,lx+lw/2,lc.y+lc.h/2,31*s,'暂 无 歌 词','999999',5)
        else
            local current=1;local pos=mp.get_property_number('time-pos',0)
            if lyric_timed then for i,l in ipairs(lyric_lines) do if l.t<=pos then current=i else break end end end
            -- The clock advances the lyric trajectory; rendering is read-only.
            local row=52*s;local anchor=lyric_timed and lc.h*.43 or row/2
            for i,l in ipairs(lyric_lines) do
                local yy=lc.y+anchor+(i-1-lyric_scroll)*row
                if yy>lc.y-row and yy<lc.y+lc.h+row then
                    local lit=lyric_timed and i==current
                    local v='default'
                    if lyric_timed and yy>lc.y and yy<lc.y+lc.h then v=state(add('lyric-line',lx,yy-row/2,lw,row,function() mp.commandv('no-osd','seek',l.t,'absolute+exact');lyric_hold=0 end)) end
                    text(a,lx,yy,(lit and 25 or 23)*s,clipped(l.text,(lit and 25 or 23)*s,lw),v=='pressed' and 'D0D0D0' or (lit or v=='hover') and WHITE or '999999',4,lc)
                end
            end
        end
        if #lyric_lines>0 then
            local first=lc.y+(lyric_timed and lc.h*.43 or 26*s)-lyric_scroll*52*s
            local last=first+(#lyric_lines-1)*52*s
            style.fade_content(a,content_start,lc,first-26*s<lc.y,last+26*s>lc.y+lc.h,math.min(100*s,lc.h*.23))
        end
    end
    draw_controls(a,w,h,s,bottom)
    stage('base')
    local base=h-bottom
    if pane then
        local p=pane
        style.shadow(a,p.x,p.y,p.w,p.h,11*s,s,.22)
        rect(a,p.x,p.y,p.w,p.h,'F8F8F8',0,11*s)
        add('drawer-shell',p.x,p.y,p.w,p.h)
        text(a,p.x+22*s,p.y+29*s,20*s,drawer=='playlist' and '播放列表' or '音频信息','3C352D')
        if drawer=='info' then
            rect(a,p.x,p.y+51*s,p.w,math.max(1,.6*s),'D2D2D2',55)
        end
        if drawer=='playlist' then playlist_draw(a,p,s) else info_draw(a,p,s) end
    end
    -- The fixed header does not rerender every time the cached spectrum scrolls.
    stage('pane')
    if drawer=='info' and pane and not eq_open then
        local p=pane;layout.spectrum=spectrum.layout.bounds(p,s)
        local b=layout.spectrum
        local card={x=p.x,y=b.content_bottom,w=p.w,h=p.y+p.h-b.content_bottom}
        -- Continue the information viewport's bottom shadow behind the raised
        -- card. Its opaque rounded fill masks the center, leaving only the two
        -- corner pockets shaded instead of cutting the shadow off horizontally.
        if scroll<(layout.scroll_max or 0)-.5 then
            local depth=11*s
            for i=0,math.ceil(depth)-1 do
                local t=1-(i+.5)/depth
                rect(a,card.x,card.y+i,card.w,math.min(1,depth-i),'000000',math.floor(255*(1-.18*t*t*(3-2*t))+.5))
            end
        end
        style.shadow(a,card.x,card.y,card.w,card.h,11*s,s,.10)
        rect(a,card.x,card.y,card.w,card.h,'DDDDDD',0,11*s)
        rect(a,card.x+s*.7,card.y+s*.7,card.w-s*1.4,card.h-s*1.4,'F8F8F8',0,10.3*s)
        spectrum.layout.header(a,b,spectrum.span,'777777')
        local pos=media_time(mp.get_time())
        art.spectrum(spectrum.visible(pos),pos,layout.spectrum,spectrum.revision,spectrum.span,spectrum.rate)
    end
    draw_popups(a,w,h,s,top,bottom,base)
    -- Native bitmap progress is above ASS; cut it out behind the anchored
    -- volume popup so crossing the footer cannot slice through its text.
    if layout.volume then obstacles[#obstacles+1]=layout.volume.shell end
    if not eq_open then art.retain(46) end
    art.end_frame()
    draw_tooltip(a,w,h,s,obstacles)
    stage('popups')
    local data=a.text
    if overlay.data~=data or overlay.res_x~=w or overlay.res_y~=h then overlay.res_x=w;overlay.res_y=h;overlay.data=data;art.overlay(overlay) end
    stage('submit')
    finish_frame(w,h,pane,cx,cy,r,started,stages)
end
local function mode(value)
    local was=active;active=value=='audio';library.cancel();pressed=nil
    if active then animation_timer.wake() else animation_timer.stop() end
    audio_window.mode(active)
    if not active then
        if was then
            theme.clear();spectrum.clear();art.clear();playback.leave();qualityview.reset();last_turntable=nil
            turntable:remove();motion:remove();seekbar:remove();overlay:remove()
            scene_record=nil;cover_geometry=nil;drawer=nil;target=nil;progress=0;focus_search(false);eq.mode(false);eq_open=false
            if saved_speed then mp.set_property_number('speed',saved_speed);saved_speed=nil end
            mp.set_property_native('user-data/viewer/audio-layout',{})
        end
        animation.present(false);bind();return
    end
    focus_search(false)
    item=library.current();spectrum.set(item,art.release_image);sections=details.read(item);refresh_quality();qualityview.reset();angle=0;query='';scroll=0;lyric_scroll=0;lyric_auto=true;eq.mode(true)
    if not was then saved_speed=mp.get_property_number('speed',1) end
    if audio_speed then mp.set_property_number('speed',audio_speed) end
    theme.apply(item.path,function() if active then dirty=true end end)
    text_cache={};selection.clear();scrolling.pane:reset(0);scrolling.eq:reset(eqview.scroll);scrolling.lyrics:reset(0);scrolling.entries=nil;scrolling.reveal=target=='playlist'
    record.reset(mp.get_property_native('pause',false),mp.get_time());cover_geometry=nil
    mp.set_property('osd-level','0');mp.set_property('cursor-autohide','no')
    mp.set_property_native('user-data/viewer/info-visible',false)
    for _,p in ipairs({'video-margin-ratio-left','video-margin-ratio-right','video-margin-ratio-top','video-margin-ratio-bottom','video-zoom','video-pan-x','video-pan-y'}) do mp.set_property_number(p,0) end
    -- Native audio sizing owns initial fit; never schedule a second resize.
    window.claim_initial_fit()
    lyrics();lyrics_on=#lyric_lines>0;rebuild_queue();bind();dirty=true
end
mp.register_event('start-file',function() if active then spectrum.stop() end end)
mp.add_hook('on_preloaded',10,function(hook)
    local media=module('viewer-media')
    if media.mode(mp.get_property_native('track-list') or {})=='audio' then
        -- The generated visual background must not turn ordinary music into
        -- low-latency playback. Retain decoded PCM across short core/UI stalls;
        -- seeks/pause still use mpv's normal flush/control path. File-local
        -- ownership restores the configured buffer when switching to video.
        mp.set_property_number('file-local-options/audio-buffer',math.max(1,mp.get_property_number('audio-buffer',.2)))
        -- Select the generated gradient before playback starts. The previous
        -- video frame stays visible while loading; no flat-color shield.
        hook:defer()
        mp.set_property('file-local-options/vid','no')
        theme.prepare(library.path(mp.get_property('path','')),function() hook:cont() end)
    end
end)
mp.register_script_message('file-mode',mode)
mp.register_script_message('escape',function()
    if qualityview.opened then qualityview.close()
    elseif eq_open then eq_open=false
    elseif target or drawer then target=nil;focus_search(false);spectrum.stop()
    elseif volume_until>0 then volume_until=0
    elseif mp.get_property_native('fullscreen') then mp.set_property_native('fullscreen',false)
    else mp.commandv('quit') end
    dirty=true
end)
mp.register_script_message('toggle-info',function() if active then open_drawer('info') end end)
mp.register_script_message('toggle-playlist',function() if active then open_drawer('playlist') end end)
mp.register_script_message('previous',function() adjacent(-1) end)
mp.register_script_message('next',function() adjacent(1) end)
mp.register_script_message('wheel',function(n) wheel(tonumber(n) or 0) end)
mp.register_script_message('reveal',function() if active then library.reveal(item.path) end end)
mp.register_script_message('equalizer',function() if active then toggle_eq() end end)
mp.observe_property('mouse-pos','native',function(_,v)
    if not v or not active then return end;mouse=v
    if pressed then
        if pressed.name=='seek' then seek(v.x)
        elseif pressed.name=='eq-slider' then eqview.adjust(pressed.data,v.x,v.y)
        elseif pressed.name=='volume-slider' then volume(v.y)
        elseif pressed.name=='info-body' then
            if math.abs(v.x-pressed.startx)>4*(layout.s or 1) or math.abs(v.y-pressed.starty)>4*(layout.s or 1) then pressed.moved=true end
            selection.move(v.x,v.y)
        end
        dirty=true
    end
    local b=hit();if b and (b.name=='volume' or b.name=='volume-slider' or b.name=='volume-shell') then volume_until=mp.get_time()+1.2 end
    local link=v.hover and b and b.name=='info-body' and selection.link_at(v.x,v.y)
    local modal=mp.get_property_native('user-data/viewer/context-menu-open',false) or mp.get_property_native('user-data/mpv/console/open',false)
    if mp.get_property_native('user-data/mpv/console/open',false) then bind() end
    native.cursor(not modal and v.hover and b and b.name=='search' and 'text' or
        not modal and link and 'hand' or 'arrow')
    local key=((v.hover and b) and (b.name..':'..b.x..':'..b.y) or '')..':'..tostring(link)
    if key~=hover_key then hover_key=key;dirty=true end
    if b and b.name=='seek' then dynamic_dirty=true end
end)
for _,p in ipairs({'pause','volume','mute','speed','audio-params/samplerate','osd-dimensions','display-hidpi-scale','window-maximized','loop-file','loop-playlist','user-data/viewer/playback-mode','metadata'}) do
    mp.observe_property(p,'native',function() if active then dirty=true end end)
end
local function sync_clock()
    media_clock.position=mp.get_property_number('time-pos',0);media_clock.at=mp.get_time()
    media_clock.paused=mp.get_property_native('pause',true)
    media_clock.speed=mp.get_property_number('speed',1)
    media_clock.direction=mp.get_property('play-direction','forward')=='backward' and -1 or 1
    dynamic_dirty=true
end
for _,p in ipairs({'time-pos','pause','speed','play-direction'}) do mp.observe_property(p,'native',sync_clock) end
for _,p in ipairs({'user-data/viewer/context-menu-open','user-data/mpv/console/open','user-data/mpv/console/command-input'}) do mp.observe_property(p,'bool',function() bind();dirty=true end) end
mp.observe_property('window-minimized','bool',function() dirty=true end)
local queue_timer
mp.observe_property('playlist','native',function()
    if queue_timer then queue_timer:kill() end
    queue_timer=mp.add_timeout(.12,function() if active then rebuild_queue() end end)
end)
mp.observe_property('focused','bool',function(_,v) if not v then pressed=nil end end)
mp.register_script_message('lyrics',function() if active then lyrics_on=not lyrics_on;lyric_auto=false;lyrics();dirty=true end end)
local last_draw,last_public,last_lyric,last_spectrum=0,0,0,0
local lyric_index=0
animation_timer=animation.clock(function()
    local now=mp.get_time();local dt=math.max(0,now-last_tick);last_tick=now
    if not active then return end
    contrast.sample(theme.luminance~=nil,function() dirty=true end,theme.luminance)
    if contrast.moving() then dirty=true end
    local arm_was_moving=record.moving
    record.update(viewprop('pause',false),now)
    if viewprop('window-minimized',false) then animation.present(false);return end
    if not viewport.valid(dimensions) or not art.ready() then return end
    if art.stale then
        art.stale=false;dirty=true;dynamic_dirty=true;last_turntable=nil
        overlay.data='';motion.data='';seekbar.data=''
    end
    art.begin_update(dimensions.w,dimensions.h)
    local old=progress
    if qualityview.update(dt) then dirty=true end
    if drawer and drawer~=target then
        progress=math.max(0,progress-dt/.19)
        if progress==0 then drawer=nil;scroll=0;scrolling.pane:reset(0);selection.clear() end
    elseif target then
        if not drawer then
            -- Prepare metrics, visible rows and thumbnails off-screen before
            -- advancing the slide. Cold text work must not consume its first frame.
            drawer=target;scroll=0;scrolling.pane:reset(0);dirty=true
        else progress=math.min(1,progress+dt/.24) end
    end
    if scrolling.pane:update(now) then scroll=scrolling.pane.value;dirty=true end
    if eq_open then scrolling.eq:limit(0,eqview.maxscroll) end
    if scrolling.eq:update(now) then eqview.scroll=scrolling.eq.value;dirty=true end
    if scrolling.lyrics:update(now) then lyric_scroll=scrolling.lyrics.value;dirty=true end
    local search_target=drawer=='playlist' and mouse.hover and hit()
    search_hover:to(search_target and search_target.name=='search' and 1 or 0,now)
    if search_hover:update(now) or search_active:update(now) then dirty=true end
    animation.present(progress~=old or qualityview.progress>0 and qualityview.progress<1
        or scrolling.pane:moving() or scrolling.eq:moving() or scrolling.lyrics:moving()
        or search_hover:moving() or search_active:moving())
    if progress~=old then dirty=true end
    local old_angle=angle
    angle=(media_time(now)*18)%360
    if angle~=old_angle then
        if not dirty and item.art and cover_geometry then
            local g=cover_geometry
            art.draw(41,item.art,g.x,g.y,g.w,g.h,angle,true,g.right,eq_open and eqview.bounds or nil,g.clip);last_cover_update=now
        end
    end
    if lyric_timed and #lyric_lines>0 then
        local current=1;local pos=media_time(now)
        for i,l in ipairs(lyric_lines) do if l.t<=pos then current=i else break end end
        if current~=lyric_index then lyric_index=current;dirty=true end
        if lyrics_on and now>lyric_hold then scrolling.lyrics:to(current-1,now) end
    end
    local b=hit()
    if mouse.hover and b and (b.name=='volume' or b.name=='volume-slider' or b.name=='volume-shell') then volume_until=now+1 end
    if volume_until>0 and now>volume_until then volume_until=0;dirty=true end
    if dirty then dirty=false;last_draw=now;render() end
    if scene_record then
        if arm_was_moving or record.moving or not item.art and old_angle~=angle then draw_motion(now) end
        if dynamic_dirty or not media_clock.paused then draw_seek(now);dynamic_dirty=false end
    end
    if drawer=='info' and layout.spectrum and not eq_open and now-last_spectrum>=1/30 then
        last_spectrum=now;local pos=media_time(now)
        if target=='info' then spectrum.ensure(pos,function() dynamic_dirty=true end,art.release_image,layout.spectrum) end
        art.spectrum(spectrum.visible(pos),pos,layout.spectrum,spectrum.revision,spectrum.span,spectrum.rate)
    end
    art.end_update()
    perf.tick_ms=(mp.get_time()-now)*1000;perf.interval_ms=dt*1000
    if public_layout and viewprop('user-data/viewer/debug-info',false) and now-last_public>=.1 then
        last_public=now;public_layout.record.angle=angle;public_layout.arm=layout.arm;public_layout.seek=layout.seek
        public_layout.perf=perf;public_layout.art_stats=art.stats;public_layout.theme_ready=theme.ready
        public_layout.spectrum_window=spectrum.status(media_time(now));public_layout.spectrum=public_layout.spectrum_window.ready>0
        mp.set_property_native('user-data/viewer/audio-layout',public_layout)
    end
end)
-- A dormant audio scene must not wake at display rate during image/video use.
mp.register_event('shutdown',function() search_edit.hide();native.restore() end)

viewer_scene.on_target(function(d) dimensions=d;dirty=true end)

mp.observe_property('user-data/viewer/update','native',function() dirty=true end)
