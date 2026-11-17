-- Audio/video share chart height, one external time row and legend typography.
local M={legend_size=11,time_size=12}
function M.bounds(p,s)
    local h=math.min(90*s,p.h*.18)+4+math.min(66*s,p.h*.13)
    local b={x=p.x+22*s,y=p.y+p.h-h-22*s,w=p.w-44*s,h=h,s=s}
    b.header_y=b.y-18*s
    b.content_bottom=b.header_y-4*s
    return b
end
function M.header(a,b,span,color)
    local s=b.s or 1
    for _,v in ipairs({{b.x,7,'−'},{b.x+b.w,9,'+'}}) do
        a:new_event();a:pos(v[1],b.header_y);a:an(v[2])
        a:append(string.format('{\\fnSegoe UI\\fs%g\\bord0\\shad0\\1c&H%s&}%s%g s',M.time_size*s,color,v[3],span))
    end
end
return M
