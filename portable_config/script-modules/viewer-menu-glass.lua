-- Reuse a single compiled shader; changing position is one uniform transaction.
local M={}
local shader=mp.find_config_file('shaders/viewer-menu-glass.glsl')
local prefix='viewer-menu-glass/'
local key,original_preserve
local function write(values)
    local opts=mp.get_property_native('glsl-shader-opts',{}) or {}
    for k,v in pairs(values) do opts[prefix..k]=tostring(v) end
    mp.set_property_native('glsl-shader-opts',opts)
end
function M.hide()
    if not key then return end
    write({enabled=0});key=nil
    if original_preserve~=nil then mp.set_property_native('interpolation-preserve',original_preserve);original_preserve=nil end
end
function M.show(layouts,d)
    local vo=mp.get_property('current-vo','')
    if vo~='gpu' and vo~='gpu-next' then M.hide();return end
    local function margin(side,size) return math.floor(size*mp.get_property_number('video-margin-ratio-'..side,0)+.5) end
    local left=math.max(d.ml or 0,margin('left',d.w))
    local top=math.max(d.mt or 0,margin('top',d.h))
    local right=math.min(d.w-(d.mr or 0),d.w-margin('right',d.w))
    local bottom=math.min(d.h-(d.mb or 0),d.h-margin('bottom',d.h))
    local w,h=right-left,bottom-top
    if w<=0 or h<=0 then M.hide();return end
    local parts={w,h,left,top,layouts[1].s}
    for _,l in ipairs(layouts) do parts[#parts+1]=l.x;parts[#parts+1]=l.y;parts[#parts+1]=l.w;parts[#parts+1]=l.h end
    local nextkey=table.concat(parts,':')
    if key==nextkey then return end
    local list=mp.get_property_native('glsl-shaders',{}) or {};local found=false
    for _,p in ipairs(list) do if p==shader then found=true end end
    if not found then list[#list+1]=shader;mp.set_property_native('glsl-shaders',list) end
    if original_preserve==nil then original_preserve=mp.get_property_native('interpolation-preserve',true);mp.set_property_native('interpolation-preserve',false) end
    local values={enabled=1,panel_count=math.min(#layouts,4),radius=9*layouts[1].s,spread=3*layouts[1].s}
    for i=1,math.min(#layouts,4) do
        local l=layouts[i];local suffix=i==1 and '' or tostring(i)
        values['center_x'..suffix]=(l.x-left+l.w/2)/w
        values['center_y'..suffix]=(l.y-top+l.h/2)/h
        values['half_x'..suffix]=l.w/2/w
        values['half_y'..suffix]=l.h/2/h
    end
    write(values)
    key=nextkey
end
mp.register_event('shutdown',M.hide)
return M
