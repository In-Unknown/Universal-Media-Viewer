-- Selectable ASS text using cached native font metrics calibrated to libass.
local M={runs={},document={},anchor=nil,focus=nil,dragging=false}
local metrics=assert(loadfile(mp.find_config_file('script-modules/viewer-text-metrics.lua')))()
local widths,cache_count={},0
local function chars(value)
    local out={};for c in value:gmatch('[%z\1-\127\194-\244][\128-\191]*') do out[#out+1]=c end;return out
end
local function width(text,size)
    if text=='' then return 0 end
    local key=size..':'..text
    if widths[key] then return widths[key] end
    local w=metrics.width(text,size)
    if cache_count>3000 then widths={};cache_count=0 end
    widths[key]=w;cache_count=cache_count+1
    return w
end
M.width=width
function M.clear() M.anchor=nil;M.focus=nil;M.dragging=false end
function M.selected() return M.anchor and M.focus and M.anchor~=M.focus end
function M.begin(clip)
    M.runs={};M.document={};M.clip=clip
end
function M.text(a,x,y,size,value,color,label,rect,link)
    value=tostring(value or '')
    local c=chars(value);local start=#M.document
    for _,ch in ipairs(c) do M.document[#M.document+1]=ch end
    M.document[#M.document+1]='\n'
    local run={x=x,y=y,size=size,chars=c,start=start,text=value,w=width(value,size),link=link}
    M.runs[#M.runs+1]=run
    if M.selected() then
        local lo,hi=math.min(M.anchor,M.focus),math.max(M.anchor,M.focus)
        local first,last=math.max(0,lo-start),math.min(#c,hi-start)
        if last>first then
            local left=x+width(table.concat(c,'',1,first),size)
            local right=x+width(table.concat(c,'',1,last),size)
            local top=math.max(y,M.clip.y);local bottom=math.min(y+size*1.2,M.clip.y+M.clip.h)
            left=math.max(left,M.clip.x);right=math.min(right,M.clip.x+M.clip.w)
            rect(a,left,top,right-left,bottom-top,'966132',45,1)
        end
    end
    label(a,x,y,size,value,7,nil,nil,color,M.clip)
end
function M.link_at(x,y)
    local c=M.clip
    if not c or x<c.x or x>=c.x+c.w or y<c.y or y>=c.y+c.h then return nil end
    for _,r in ipairs(M.runs) do
        if r.link and x>=r.x and x<r.x+r.w and y>=r.y and y<r.y+r.size*1.2 then return r.link end
    end
end
local function hit(x,y)
    local nearest,dist
    for _,r in ipairs(M.runs) do
        local dy=math.max(r.y-y,0,y-r.y-r.size*1.25)
        local dx=math.max(r.x-x,0,x-r.x-r.w)
        local distance=dy*10+dx
        if not dist or distance<dist then nearest=r;dist=distance end
    end
    if not nearest then return 0 end
    local previous=0
    for i=1,#nearest.chars do
        local edge=width(table.concat(nearest.chars,'',1,i),nearest.size)
        if x-nearest.x<(previous+edge)/2 then return nearest.start+i-1 end
        previous=edge
    end
    return nearest.start+#nearest.chars
end
function M.down(x,y) M.anchor=hit(x,y);M.focus=M.anchor;M.dragging=true end
function M.move(x,y) if M.dragging then M.focus=hit(x,y) end end
function M.up(x,y) M.move(x,y);M.dragging=false end
function M.value()
    if not M.selected() then return '' end
    return table.concat(M.document,'',math.min(M.anchor,M.focus)+1,math.min(#M.document,math.max(M.anchor,M.focus)))
end
function M.copy()
    local value=M.value();if value=='' then return end
    local ok,err=mp.set_property('clipboard/text',value)
    if ok then mp.commandv('script-message-to','viewer_feedback','toast','已复制选中信息') else mp.msg.warn(err) end
end
return M
