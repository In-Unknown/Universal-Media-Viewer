-- Native complete-scene transport. On the distributed, older core this module
-- is deliberately inert; no unsupported command is sent and no API is replaced.
if package.loaded['viewer-scene'] then return package.loaded['viewer-scene'] end
local M={enabled=false,on_target=function() end,root_ready=function() end}
package.loaded['viewer-scene']=M
local available=false
for _,command in ipairs(mp.get_property_native('command-list',{})) do
    if command.name=='viewer-scene-part' then available=true;break end
end
if not available then return M end
local native_command,native_async=mp.command_native,mp.command_native_async
local native_commandv=mp.commandv
if not mp.get_property_native('options/viewer-scenes',false) then return M end
M.enabled=true
local utils=require 'mp.utils'
local producer=mp.get_script_name()
local layers,bitmaps={},{}
local target,packet,dirty,loaded=nil,nil,true,true
local root_ready=false
function M.root_ready()
    if not root_ready then root_ready=true;dirty=true end
end
local dimensions_callbacks={}
local refresh_target
function M.on_target(callback) refresh_target=callback end
local observe=mp.observe_property
function mp.observe_property(name,kind,callback)
    if name=='osd-dimensions' then dimensions_callbacks[#dimensions_callbacks+1]=callback end
    return observe(name,kind,callback)
end
local function same(a,b)
    return a and b and a.window_epoch==b.window_epoch and a.content_epoch==b.content_epoch
end
local function status()
    local s=native_command({'viewer-scene-status'})
    return s and s.enabled and s.width>0 and s.height>0 and s or nil
end
function M.begin(d,observed)
    if packet then return d and packet.width==d.w and packet.height==d.h end
    local s=observed or status()
    if not s or not s['window-drawable'] or not d or s.width~=d.w or s.height~=d.h then return false end
    packet=s
    if not same(target,s) then dirty=true end
    return true
end
local function capture_target()
    if packet then return packet end
    local d=mp.get_property_native('osd-dimensions')
    return M.begin(d) and packet or nil
end
function M.viewport()
    local s=packet or status()
    if not s or not s['window-drawable'] then return nil end
    local d={w=s.width,h=s.height,par=1}
    return M.begin(d,s) and d or nil
end
local function release(id)
    if id then native_command({'viewer-scene-release',id}) end
end
local function intercept(args)
    local name=args.name or args._name or args[1]
    if name=='osd-overlay' then
        if args.hidden then return false end -- measurement remains native
        local id=args.id or args[2]
        local format=args.format or args[3]
        if format=='none' then
            if layers[id] then layers[id]=nil;dirty=true end
            return true,{}
        end
        local s=capture_target();if not s then return true,{} end
        local data=args.data or args[4] or ''
        local previous=layers[id]
        if previous and previous.data==data and same(previous.target,s) and
            previous.res_x==(args.res_x or args[5]) and previous.res_y==(args.res_y or args[6]) and
            previous.z==(args.z or args[7] or 0) then return true,{} end
        if not previous and data=='' then return true,{} end
        layers[id]=data~='' and {data=data,res_x=args.res_x or args[5],
            res_y=args.res_y or args[6],z=args.z or args[7] or 0,target=s} or nil
        dirty=true
        return true,{}
    elseif name=='overlay-add' then
        local id=args.id or args[2]
        local s=capture_target();if not s then return true,{} end
        local width,height,stride=args.w or args[8],args.h or args[9],args.stride or args[10]
        local resource,err=native_command({'viewer-scene-upload',utils.format_json({
            pointer=args.file or args[5],w=width,h=height,stride=stride})})
        if not resource then return true,nil,err end
        if bitmaps[id] then release(bitmaps[id].resource) end
        bitmaps[id]={resource=resource.resource,x=args.x or args[3],y=args.y or args[4],
            w=width,h=height,dw=width,dh=height,target=s}
        dirty=true
        return true,{}
    elseif name=='overlay-remove' then
        local id=args.id or args[2]
        if bitmaps[id] then release(bitmaps[id].resource);bitmaps[id]=nil;dirty=true end
        return true,{}
    end
    return false
end
function mp.command_native(args,...)
    local handled,value,err=intercept(args)
    if handled then return value,err end
    return native_command(args,...)
end
function mp.commandv(...)
    local args={...};local handled,value,err=intercept(args)
    if handled then return value,err end
    return native_commandv(...)
end
function mp.command_native_async(args,callback)
    local handled,value,err=intercept(args)
    if handled then
        -- Bitmap ownership has crossed into native memory before returning.
        if callback then callback(value~=nil,value,err) end
        return 0
    end
    return native_async(args,callback)
end
local function flush()
    -- A synchronous mpv query itself wakes the Lua client. Never poll from an
    -- idle callback: only actual renderer/property changes schedule a commit.
    if not dirty then packet=nil;return end
    dirty=false
    local s=status()
    if not s then packet=nil;return end
    if not same(target,s) then
        local previous=target;target=s;dirty=true
        root_ready=false
        -- Viewport-only layers can persist across loads, but never stretch.
        local passive=producer=='console' or producer=='viewer_feedback' or producer=='viewer_menu'
        if previous and previous.width==s.width and previous.height==s.height and
            (passive or previous.content_epoch==s.content_epoch) then
            for _,layer in pairs(layers) do layer.target=s end
            for _,bitmap in pairs(bitmaps) do bitmap.target=s end
        end
        local d=mp.get_property_native('osd-dimensions')
        if not d or d.w~=s.width or d.h~=s.height then
            d={w=s.width,h=s.height,par=1}
        end
        if s['window-drawable'] then
            packet=s
            for _,callback in ipairs(dimensions_callbacks) do callback('osd-dimensions',d) end
            if refresh_target then refresh_target(d) end
        end
    end
    if not loaded then packet=nil;return end
    local ass,images={},{}
    for _,layer in pairs(layers) do
        if not same(layer.target,s) then packet=nil;return end
        ass[#ass+1]={data=layer.data,res_x=math.floor(layer.res_x+.5),
            res_y=math.floor(layer.res_y+.5),z=layer.z}
    end
    for _,bitmap in pairs(bitmaps) do
        if not same(bitmap.target,s) then packet=nil;return end
        images[#images+1]={resource=bitmap.resource,x=bitmap.x,y=bitmap.y,
            w=bitmap.w,h=bitmap.h,dw=bitmap.dw,dh=bitmap.dh}
    end
    local json=utils.format_json({producer=producer,window_epoch=s.window_epoch,
        content_epoch=s.content_epoch,width=s.width,height=s.height,dpi=s.dpi,
        ass=ass,bitmaps=images,root_ready=root_ready})
    local result=native_command({'viewer-scene-part',json})
    if result then dirty=false end
    packet=nil
end
mp.register_idle(flush)
for _,property in ipairs({'vo-configured','osd-dimensions','window-minimized','window-maximized','fullscreen',
    'display-hidpi-scale'}) do
    observe(property,'native',function() dirty=true;packet=nil end)
end
mp.register_event('start-file',function() loaded=false;packet=nil;root_ready=false end)
mp.register_event('file-loaded',function() loaded=true;dirty=true end)
mp.register_event('shutdown',function()
    for _,bitmap in pairs(bitmaps) do release(bitmap.resource) end
end)
return M
