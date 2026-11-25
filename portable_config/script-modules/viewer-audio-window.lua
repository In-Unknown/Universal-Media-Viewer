-- 1056 x 752 logical pixels, i.e. 2112 x 1504 at 200% DPI.
local scene=package.loaded['viewer-scene']
if scene and scene.enabled then
    return function()
        local M={active=false}
        function M.mode(active)
            M.active=active
            mp.set_property_native('viewer-audio-window',active)
        end
        function M.update() end
        function M.schedule() end
        return M
    end
end
local ffi=require 'ffi'
ffi.cdef[[int viewer_audio_window_mode(void *,int);int viewer_audio_window_fit(void *);]]
local policy=ffi.load(mp.find_config_file('script-modules/viewer-audio-window.dll'))
return function(native)
    local M={active=false};local pending
    function M.update()
        local hwnd=native.handle();if not hwnd then return end
        if mp.get_property_native('window-minimized',false) then return end
        local expanded=mp.get_property_native('fullscreen',false) or mp.get_property_native('window-maximized',false)
        policy.viewer_audio_window_mode(hwnd,M.active and not expanded and 1 or 0)
        if M.active and not expanded then policy.viewer_audio_window_fit(hwnd) end
    end
    function M.schedule()
        if pending then pending:kill() end
        pending=mp.add_timeout(.06,M.update)
    end
    function M.mode(active)
        M.active=active
        M.update();M.schedule()
    end
    for _,p in ipairs({'display-hidpi-scale','fullscreen','window-maximized'}) do
        mp.observe_property(p,'native',function() if M.active then M.schedule() end end)
    end
    mp.register_event('shutdown',function() M.active=false;M.update() end)
    return M
end
