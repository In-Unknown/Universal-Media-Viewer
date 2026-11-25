-- One validity contract for every window-sized renderer. A minimized Win32
-- client can report 314x50; it is not a layout and must never replace a scene.
local ffi=require 'ffi'
local native=assert(loadfile(mp.find_config_file('script-modules/viewer-native.lua')))()
ffi.cdef[[int __stdcall IsIconic(void *);int viewer_window_guard_install(void *);]]
local guard=ffi.load(mp.find_config_file('script-modules/viewer-window-guard.dll'))
local u=ffi.load('user32')
local M={}
local scene=assert(loadfile(mp.find_config_file('script-modules/viewer-scene.lua')))()
function M.valid(d)
    if not d or not d.w or not d.h or d.w<64 or d.h<64 then return false end
    if scene.enabled then return scene.begin(d) end
    local hwnd=native.handle()
    if hwnd then
        guard.viewer_window_guard_install(hwnd)
        if u.IsIconic(hwnd)~=0 then return false end
        local r=ffi.new('VIEW_RECT[1]')
        if u.GetClientRect(hwnd,r)==0 then return false end
        if r[0].right-r[0].left~=d.w or r[0].bottom-r[0].top~=d.h then return false end
    elseif not mp.get_property_native('vo-configured',false) then return false end
    return true
end
function M.read()
    if scene.enabled then return scene.viewport() end
    local d=mp.get_property_native('osd-dimensions')
    return M.valid(d) and d or nil
end
-- Reject submission while the observed viewport disagrees with the client.
-- ASS resolutions may be logical units (console), not physical client pixels.
-- This guards submission, not a later asynchronous VO/DWM presentation.
function M.publish(layer)
    if layer.data=='' then layer:remove();return true end
    local d=M.read()
    if not d then return false end
    mp.command_native({name='osd-overlay',id=layer.id,format='ass-events',data=layer.data,
        res_x=math.floor(layer.res_x+.5),res_y=math.floor(layer.res_y+.5),z=layer.z})
    return true
end
return M
