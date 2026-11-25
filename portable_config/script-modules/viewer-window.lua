-- Shared window behavior; file mode controls only initial fit and canvas UI.
return function(native)
    local M={initial_fit=false}
    function M.claim_initial_fit()
        if M.initial_fit or mp.get_property_native('user-data/viewer/window-fitted',false) then return false end
        M.initial_fit=true;mp.set_property_native('user-data/viewer/window-fitted',true);return true
    end
    function M.fit_initial(image_mode,chrome,aspect,height,maxw,maxh)
        if not M.claim_initial_fit() then return end
        if mp.get_property_native('fullscreen') or mp.get_property_native('window-maximized') then return end
        local w,h=mp.get_property_number('dwidth'),mp.get_property_number('dheight')
        if w and h and h>0 then native.fit(aspect or w/h,image_mode and chrome or 0,height,maxw,maxh) end
    end
    local size_request=0
    function M.toggle_size()
        size_request=size_request+1;local request=size_request
        local target=not mp.get_property_native('window-maximized',false)
        local scene=package.loaded['viewer-scene']
        if scene and scene.enabled then
            mp.commandv('viewer-window-target',target and 'maximized' or 'normal')
            return
        end
        if mp.get_property_native('fullscreen',false) then
            mp.set_property_native('fullscreen',false)
            mp.add_timeout(0,function()
                if request==size_request and not mp.get_property_native('fullscreen',false)
                    and not mp.get_property_native('window-minimized',false) then mp.set_property_native('window-maximized',target) end
            end)
        else mp.set_property_native('window-maximized',target) end
    end
    function M.drag()
        if not mp.get_property_native('fullscreen',false) then native.begin_drag() end
    end
    return M
end
