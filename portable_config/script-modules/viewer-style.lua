-- Shared typography and soft depth cues. Coordinates are physical OSD pixels.
local M={sizes={16,20,26,36}}
local scroll_cache,scroll_keys={},{}
function M.font(size,scale)
    scale=scale or 1;local value=size/scale;local best=M.sizes[1]
    for _,n in ipairs(M.sizes) do if math.abs(n-value)<math.abs(best-value) then best=n end end
    return best*scale
end
function M.shadow(a,x,y,w,h,r,s,opacity)
    a:new_event();a:pos(0,0);a:an(7)
    a:append(string.format('{\\bord%g\\blur%g\\shad0\\1c&H000000&\\3c&H000000&\\alpha&H%02X&}',3*s,9*s,math.floor(255*(1-(opacity or .22)))))
    a:draw_start();a:round_rect_cw(x,y+3*s,x+w,y+h+3*s,r,r);a:draw_stop()
end
-- Apply an opacity mask only to newly appended content, never to its backdrop.
-- Disjoint pixel-aligned clips preserve glyph antialiasing and selection geometry.
function M.fade_content(a,start,b,top,bottom,depth)
    if not top and not bottom then return end
    local y0,y1=math.ceil(b.y),math.floor(b.y+b.h)
    depth=math.floor(math.min(depth,(y1-y0)/2))
    if depth<1 then return end
    local bands={}
    local function ramp(y,reverse)
        local steps=math.min(32,depth)
        for i=0,steps-1 do
            local lo,hi=y+math.floor(depth*i/steps),y+math.floor(depth*(i+1)/steps)
            local t=((lo+hi)/2-y)/depth;if reverse then t=1-t end
            bands[#bands+1]={lo,hi,t*t*(3-2*t)}
        end
    end
    if top then ramp(y0,false) end
    bands[#bands+1]={y0+(top and depth or 0),y1-(bottom and depth or 0),1}
    if bottom then ramp(y1-depth,true) end
    local out={a.text:sub(1,start)}
    for event in a.text:sub(start+1):gmatch('[^\n]+') do
        local x0,x1=b.x,b.x+b.w
        local cx,cy,cr,cb=event:match('\\clip%(([%d%.%-]+),([%d%.%-]+),([%d%.%-]+),([%d%.%-]+)%)')
        local lo,hi=y0,y1
        if cx then x0,x1=tonumber(cx),tonumber(cr);lo=math.max(lo,tonumber(cy));hi=math.min(hi,tonumber(cb)) end
        local cliptop,clipbottom=lo,hi
        local _,py=event:match('\\pos%(([%d%.%-]+),([%d%.%-]+)%)')
        local fs=tonumber(event:match('\\fs([%d%.]+)'))
        if py and fs then
            py=tonumber(py);local align=tonumber(event:match('\\an(%d)')) or 7
            local anchor=align>=7 and 0 or align>=4 and .5 or 1
            local blur=tonumber(event:match('\\blur([%d%.]+)')) or 0
            lo=math.max(lo,py-fs*1.5*anchor-blur*3-2)
            hi=math.min(hi,py+fs*1.5*(1-anchor)+blur*3+2)
        end
        event=event:gsub('\\clip%([^%)]*%)','')
        for _,band in ipairs(bands) do
            if band[2]>lo and band[1]<hi and band[2]>band[1] then
                local opacity=band[3]
                local function alpha(tag,value)
                    return tag..'&H'..string.format('%02X',math.floor(255-(255-tonumber(value,16))*opacity+.5))..'&'
                end
                local faded=event:gsub('(\\alpha)&H(%x+)&',alpha):gsub('(\\[1234]a)&H(%x+)&',alpha)
                out[#out+1]=string.format('\n{\\clip(%g,%g,%g,%g)\\alpha&H%02X&}',x0,math.max(cliptop,band[1]),x1,math.min(clipbottom,band[2]),math.floor(255*(1-opacity)+.5))..faded
            end
        end
    end
    a.text=table.concat(out)
end
function M.scroll(a,b,position,maximum,s)
    if not b or maximum<=0 or b.w<=0 or b.h<=0 then return end
    -- Scroll position only changes which edges are visible. The 48 contour
    -- paths themselves are stationary; keep their exact ASS bytes across ticks.
    local key=table.concat({b.x,b.y,b.w,b.h,s,position>0 and 1 or 0,position<maximum-.5 and 1 or 0,#a.text>0 and 1 or 0},':')
    if b.card then key=key..':'..table.concat({b.card.x,b.card.y,b.card.w,b.card.h,b.card.r},':') end
    local cached=scroll_cache[key]
    if cached then a:append(cached);return end
    local start=#a.text
    local depth=math.min(18*s,b.h/4)
    if b.card then
        -- Full-width panel shadows fade vertically only. A vector card clip
        -- preserves the actual corner silhouette without leaving side gutters.
        local c=b.card;local path=require('mp.assdraw').ass_new()
        path:round_rect_cw(c.x,c.y,c.x+c.w,c.y+c.h,c.r,c.r)
        for _,edge in ipairs({{position>0,b.y,1},{position<maximum-.5,b.y+b.h,-1}}) do
            if edge[1] then for i=0,math.ceil(depth)-1 do
                local t=1-(i+.5)/depth;local opacity=.18*t*t*(3-2*t)
                local y1=edge[2]+edge[3]*i;local y2=edge[2]+edge[3]*math.min(depth,i+1)
                a:new_event();a:pos(0,0);a:an(7)
                a:append(string.format('{\\clip(4,%s)\\bord0\\shad0\\1c&H000000&\\1a&H%02X&}',path.text,math.floor(255*(1-opacity)+.5)))
                a:draw_start();a:rect_cw(b.x,math.min(y1,y2),b.x+b.w,math.max(y1,y2));a:draw_stop()
            end end
        end
        scroll_cache[key]=a.text:sub(start+1);scroll_keys[#scroll_keys+1]=key
        if #scroll_keys>16 then scroll_cache[table.remove(scroll_keys,1)]=nil end
        return
    end
    local fade=math.min(32*s,b.w/2)
    local function smooth(t) return t*t*(3-2*t) end
    for _,edge in ipairs({{position>0,b.y},{position<maximum-.5,b.y+b.h}}) do
        -- Nested translucent contours fade in both axes without a costly grid
        -- of ASS events. The outermost contour is inset: both endpoints are
        -- fully transparent, including where the viewport clips the shadow.
        if edge[1] then for i=0,23 do
            local t=(i+.5)/24
            local inset=fade*t
            local reach=depth*(1-t)
            local before=.18*smooth(i/24)
            local after=.18*smooth((i+1)/24)
            local opacity=(after-before)/(1-before)
            a:new_event();a:pos(0,0);a:an(7)
            a:append(string.format('{\\clip(%g,%g,%g,%g)\\bord0\\shad0\\1c&H000000&\\1a&H%02X&}',b.x,b.y,b.x+b.w,b.y+b.h,math.floor(255*(1-opacity)+.5)))
            local radius=math.min(reach,(b.w-2*inset)/2)
            a:draw_start();a:round_rect_cw(b.x+inset,edge[2]-reach,b.x+b.w-inset,edge[2]+reach,radius,radius);a:draw_stop()
        end end
    end
    scroll_cache[key]=a.text:sub(start+1);scroll_keys[#scroll_keys+1]=key
    if #scroll_keys>16 then scroll_cache[table.remove(scroll_keys,1)]=nil end
end
return M
