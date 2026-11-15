-- Blur only the media behind the menu. OUTPUT is the scaled video surface;
-- ASS stays above it so menu text remains sharp. No screenshots or CPU copies.
local utils=require 'mp.utils'
local M={}
local paths,by_geometry,key={},{},nil
local generation=0
local prefix=utils.join_path(os.getenv('TEMP') or '.', 'mpv-menu-glass-'..mp.get_property_number('pid',0))
local function shaders_without_menu()
    local list={}
    for _,path in ipairs(mp.get_property_native('glsl-shaders',{}) or {}) do
        if not paths[path] then list[#list+1]=path end
    end
    return list
end
function M.hide()
    if key then mp.set_property_native('glsl-shaders',shaders_without_menu());key=nil end
end
function M.show(l,d)
    local vo=mp.get_property('current-vo','')
    if vo~='gpu' and vo~='gpu-next' then M.hide();return end
    -- OUTPUT is already cropped to the visible video viewport. Negative OSD
    -- margins describe the offscreen part of a zoomed image, not this texture.
    local function margin(side,size)
        return math.floor(size*mp.get_property_number('video-margin-ratio-'..side,0)+.5)
    end
    local left=math.max(d.ml or 0,margin('left',d.w))
    local top=math.max(d.mt or 0,margin('top',d.h))
    local right=math.min(d.w-(d.mr or 0),d.w-margin('right',d.w))
    local bottom=math.min(d.h-(d.mb or 0),d.h-margin('bottom',d.h))
    local w,h=right-left,bottom-top
    if w<=0 or h<=0 then M.hide();return end
    local x,y=l.x-left,l.y-top
    local next_key=table.concat({x,y,l.w,l.h,w,h,l.s},':')
    if key==next_key then return end
    local path=by_geometry[next_key]
    if not path then
        -- mpv caches parsed shaders by filename, even after removal from the list.
        -- Never overwrite a shader with different coordinates. Reusing an unchanged
        -- geometry is safe; keep files available until the renderer shuts down.
        generation=generation+1
        path=prefix..'-'..generation..'.glsl'
        local source=string.format([[//!HOOK OUTPUT
//!BIND HOOKED
//!DESC Viewer menu frosted backdrop
vec4 hook() {
    vec2 p = HOOKED_pos * vec2(%.9f, %.9f);
    vec2 center = vec2(%.9f, %.9f);
    vec2 halfsize = vec2(%.9f, %.9f);
    float radius = %.9f;
    vec2 q = abs(p-center) - halfsize + radius;
    float edge = length(max(q,vec2(0.0))) + min(max(q.x,q.y),0.0) - radius;
    vec4 original = HOOKED_tex(HOOKED_pos);
    if (edge >= 0.0) return original;
    vec4 blurred = vec4(0.0);
    float total = 0.0;
    for (int y=-3;y<=3;y++) {
        for (int x=-3;x<=3;x++) {
            vec2 delta = vec2(float(x),float(y));
            float weight = exp(-dot(delta,delta)/5.0);
            blurred += HOOKED_tex(clamp(HOOKED_pos + delta * vec2(%.9f, %.9f), vec2(0.0), vec2(1.0))) * weight;
            total += weight;
        }
    }
    return mix(original,blurred/total,smoothstep(0.0,1.5,-edge));
}
]],w,h,x+l.w/2,y+l.h/2,l.w/2,l.h/2,9*l.s,3*l.s/w,3*l.s/h)
        local f,err=io.open(path,'wb')
        if not f then mp.msg.warn('Menu backdrop: '..tostring(err));return end
        f:write(source);f:close()
        paths[path]=true;by_geometry[next_key]=path
    end
    local list=shaders_without_menu();list[#list+1]=path
    local ok=mp.set_property_native('glsl-shaders',list)
    if ok then key=next_key end
end
mp.register_event('shutdown',function()
    M.hide()
    for path in pairs(paths) do os.remove(path) end
end)
return M
