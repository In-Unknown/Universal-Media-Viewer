-- The foreground is shared by every popup panel. Geometry is in physical pixels.
local style=assert(loadfile(mp.find_config_file('script-modules/viewer-style.lua')))()
local escaped,escaped_count={},0
local function escape(value)
    local cached=escaped[value]
    if cached then return cached end
    if escaped_count>=512 then escaped={};escaped_count=0 end
    cached=mp.command_native({'escape-ass',value})
    escaped[value]=cached;escaped_count=escaped_count+1
    return cached
end
local function rect(a,x,y,w,h,c,alpha,r,clip)
    a:new_event();a:pos(0,0);a:an(7);a:append(string.format('{\\bord0\\shad0\\1c&H%s&\\1a&H%02X&}',c,alpha or 0))
    if clip then a:append(clip) end
    a:draw_start();a:round_rect_cw(x,y,x+w,y+h,r or 0,r or 0);a:draw_stop()
end
local function text(a,s,x,y,size,value,color,align,clip)
    size=style.font(size,s)
    a:new_event();a:pos(x,y);a:an(align or 4)
    a:append(string.format('{\\fnSegoe UI\\fs%g\\bord0\\shad0\\1c&H%s&}',size,color or 'EEEEEE'))
    if clip then a:append(string.format('{\\clip(%g,%g,%g,%g)}',clip.x,clip.y,clip.x+clip.w,clip.y+clip.h)) end
    a:append(escape(value))
end
return function(a,layout,panel,depth)
    local x,y,w,h=layout.x,layout.y,layout.w,layout.h
    local row,pad,count=layout.row,layout.pad,layout.count
    local s,offset=layout.s,layout.offset
    local items,selected=panel.items,panel.selected
    -- Soft outer shadow, translucent charcoal glass and a fine lit rim.
    style.shadow(a,x,y,w,h,9*s,s,.28)
    rect(a,x,y,w,h,'858585',158,9*s)
    rect(a,x+s,y+s,w-2*s,h-2*s,'242424',depth==1 and 55 or 0,8*s)
    local head=0
    local clip=string.format('{\\clip(%g,%g,%g,%g)}',x,y+pad+head,x+w,y+pad+head+count*row)
    for i=math.floor(offset)+1,math.min(#items,math.ceil(offset+count)) do
        local item=items[i];local ry=y+pad+head+(i-1-offset)*row
        if i==selected and not item.disabled then rect(a,x+5*s,ry,w-10*s,row,'C0C0C0',204,5*s,clip) end
        local c=item.disabled and '888888' or 'EEEEEE'
        if item.checked then text(a,s,x+16*s,ry+row/2,16*s,'✓','97CE48',4,{x=x,y=math.max(ry,y+pad+head),w=w,h=math.min(ry+row,y+pad+head+count*row)-math.max(ry,y+pad+head)}) end
        local hint=item.children and '›' or item.hint
        local reserve=hint and (item.children and 22*s or 56*s) or 8*s
        text(a,s,x+36*s,ry+row/2,18*s,item.text,c,4,{x=x+36*s,y=math.max(ry,y+pad+head),w=w-48*s-reserve,h=math.min(ry+row,y+pad+head+count*row)-math.max(ry,y+pad+head)})
        if hint then text(a,s,x+w-16*s,ry+row/2,item.children and 23*s or 14*s,hint,'BBBBBB',6,{x=x,y=math.max(ry,y+pad+head),w=w,h=math.min(ry+row,y+pad+head+count*row)-math.max(ry,y+pad+head)}) end
        layout.items[#layout.items+1]={text=item.text,index=i,y=ry,disabled=item.disabled or false}
    end
    if offset>0 then text(a,s,x+w/2,y+4*s,12*s,'⌃','CCCCCC') end
    if offset+count<#items then text(a,s,x+w/2,y+h-3*s,12*s,'⌄','CCCCCC') end
    style.scroll(a,{x=x+5*s,y=y+pad+head,w=w-10*s,h=count*row},offset*row,math.max(0,#items-count)*row,s)
end
