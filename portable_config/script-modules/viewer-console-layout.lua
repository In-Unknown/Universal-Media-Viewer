-- Command console text has three disjoint regions. Wrapping is cached on each
-- log entry; typing never measures or rebuilds already wrapped log text.
local M={}
local function ends(text)
    local out={0}
    for i=1,#text do
        local nextbyte=text:byte(i+1)
        if not nextbyte or nextbyte<128 or nextbyte>=192 then out[#out+1]=i end
    end
    return out
end
local function fit(text,width,measure,tail)
    local positions=ends(text)
    local lo,hi=0,#positions-1
    while lo<hi do
        local mid=math.ceil((lo+hi)/2)
        local part=tail and text:sub(positions[#positions-mid]+1) or text:sub(1,positions[mid+1])
        if measure(part)<=width then lo=mid else hi=mid-1 end
    end
    return tail and positions[#positions-lo] or positions[lo+1]
end
function M.input(before,after,prompt,width,measure)
    local room=math.max(1,width-measure(prompt..' …')-4)
    local start=measure(before)>room and fit(before,room,measure,true) or 0
    return (start>0 and '…' or '')..before:sub(start+1),after
end
function M.wrap(entry,key,width,measure)
    if entry.wrap_key==key then return entry.wrap_rows end
    local rows={}
    for line in (entry.text:gsub('\r\n','\n'):gsub('\r','\n')..'\n'):gmatch('(.-)\n') do
        line=line:gsub('\t','    ')
        while line~='' and measure(line)>width do
            local finish=fit(line,width,measure,false)
            if finish==0 then finish=ends(line)[2] end
            rows[#rows+1]=line:sub(1,finish);line=line:sub(finish+1)
        end
        rows[#rows+1]=line
    end
    entry.wrap_key,entry.wrap_rows=key,rows
    return rows
end
-- Prefix totals refer to immutable log entries. Appending measures only the new
-- entries; replacing, trimming the buffer head or reflowing starts a new index.
local index={}
function M.rows(buffer,offset,limit,key,width,measure)
    if index.buffer~=buffer or index.key~=key or index.first~=buffer[1] or #index.ends>#buffer then
        index={buffer=buffer,key=key,first=buffer[1],ends={}}
    end
    local ends=index.ends
    local total=ends[#ends] or 0
    for i=#ends+1,#buffer do
        total=total+#M.wrap(buffer[i],key,width,measure)
        ends[i]=total
    end
    local maximum=math.max(0,total-limit)
    offset=math.max(0,math.min(offset,maximum))
    local first=math.max(1,total-offset-limit+1)
    local last=total-offset
    local lo,hi=1,#ends+1
    while lo<hi do
        local mid=math.floor((lo+hi)/2)
        if ends[mid]<first then lo=mid+1 else hi=mid end
    end
    local rows={}
    for i=lo,#buffer do
        local base=ends[i-1] or 0
        for j=math.max(1,first-base),math.min(ends[i],last)-base do
            rows[#rows+1]={text=buffer[i].wrap_rows[j],style=buffer[i].style or ''}
        end
        if ends[i]>=last then break end
    end
    return rows,offset,offset<maximum,offset>0,total
end

M.thumb_width=5
M.thumb_gap=6
function M.content_width(window_width,margin)
    return math.max(1,window_width-margin-math.max(margin,2*M.thumb_gap+M.thumb_width))
end

function M.thumb(ass,right,top,bottom,total,visible,offset)
    if visible<=0 or total<=visible then return end
    local span=bottom-top
    if span<=M.thumb_width then return end
    local height=math.min(span,math.max(M.thumb_width,span*visible/total))
    local travel=span-height
    local maximum=total-visible
    local y=top+travel*(1-offset/maximum)
    local x=right-M.thumb_gap-M.thumb_width
    local radius=M.thumb_width/2
    ass:new_event();ass:pos(0,0);ass:an(7)
    ass:append('{\\bord0\\blur0\\shad0\\1c&HE0E0E0&\\1a&H38&}')
    ass:draw_start();ass:round_rect_cw(x,y,x+M.thumb_width,y+height,radius,radius);ass:draw_stop()
    return {x=x,y=y,w=M.thumb_width,h=height,top=top,travel=travel,maximum=maximum}
end
-- A local input section leaves title-bar and player controls clickable. mpv
-- captures the section selected on mouse-down until the button is released.
function M.thumb_input(on_scroll)
    local section='viewer-console-log-thumb'
    local current,grab,enabled
    local function pointer_y() return mp.get_property_native('mouse-pos',{}).y end
    local function move()
        local y=pointer_y()
        if not (current and grab and y) then return end
        local fraction=(y/current.scale-current.top-grab*current.h)/current.travel
        on_scroll(math.floor(current.maximum*(1-math.max(0,math.min(1,fraction)))+.5))
    end
    mp.set_key_bindings({
        {'MOUSE_MOVE',move},
        {'MBTN_LEFT',nil,function()
            local y=pointer_y()
            if current and y then grab=(y/current.scale-current.y)/current.h end
        end,function() move();grab=nil end},
    },section,'force')
    return function(thumb,scale)
        current=thumb
        if not thumb then
            if enabled then mp.disable_key_bindings(section) end
            grab=nil;enabled=false;return
        end
        thumb.scale=scale
        mp.set_mouse_area(math.floor((thumb.x-2)*scale),math.floor(thumb.y*scale),
            math.ceil((thumb.x+thumb.w+2)*scale),math.ceil((thumb.y+thumb.h)*scale),section)
        if not enabled then mp.enable_key_bindings(section);enabled=true end
    end
end

function M.draw(ass,rows,x,right,top,bottom,height,style,escape,overflow_top,overflow_bottom)
    for i,row in ipairs(rows) do
        local y=bottom-(#rows-i+1)*height
        local function band(a,b,alpha)
            if b<=a then return end
            ass:new_event();ass:pos(x,y);ass:an(7)
            ass:append(style..row.style..string.format('{\\an7\\q2\\clip(%g,%g,%g,%g)\\alpha&H%02X&}',x,a,right,b,alpha))
            ass:append(escape(row.text))
        end
        local a,b=math.max(top,y),math.min(bottom,y+height)
        local edge=(i==1 and overflow_top) or (i==#rows and overflow_bottom)
        if edge then
            for n=0,15 do
                local t=(n+.5)/16
                local opacity=math.min(1,(i==1 and overflow_top) and t/.3 or 1,
                    (i==#rows and overflow_bottom) and (1-t)/.3 or 1)
                band(a+(b-a)*n/16,a+(b-a)*(n+1)/16,math.floor(255*(1-opacity)))
            end
        else band(a,b,0) end
    end
end
return M
