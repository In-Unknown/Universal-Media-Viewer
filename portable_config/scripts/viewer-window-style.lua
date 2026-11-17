-- Native fallback supports Windows 10; DWM owns corners/shadows on Windows 11.
local ffi=require 'ffi'
local native=assert(loadfile(mp.find_config_file('script-modules/viewer-native.lua')))()
ffi.cdef[[int viewer_window_style(void *,int);]]
local policy=ffi.load(mp.find_config_file('windows/viewer-window-style-v5.dll'))
local last
local function apply()
    local w=native.handle();if not w then return end
    local expanded=mp.get_property_native('fullscreen',false) or mp.get_property_native('window-maximized',false)
    local key=tostring(w)..':'..tostring(expanded)
    if last==key then return end
    local mode=policy.viewer_window_style(w,expanded and 1 or 0)
    if mode~=0 then last=key end
    mp.set_property_native('user-data/viewer/window-style',{rounded=not expanded and mode>0,shadow=not expanded and mode>0,backend=mode==2 and 'dwm' or mode==1 and 'native-fallback' or 'unavailable'})
end
for _,p in ipairs({'fullscreen','window-maximized','vo-configured'}) do mp.observe_property(p,'native',apply) end
mp.register_event('file-loaded',apply)
