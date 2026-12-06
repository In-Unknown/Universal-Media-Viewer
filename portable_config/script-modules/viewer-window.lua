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
    -- Native hit testing must already know the button rect when the first
    -- mouse event arrives, even if Lua has not processed a hover event yet.
    function M.left_button_area(name, handler)
        local section=mp.get_script_name()..'-'..name
        mp.add_key_binding(nil,name,handler,{complex=true})
        mp.set_key_bindings({{'MBTN_LEFT','script-binding '..mp.get_script_name()..'/'..name}},section,'force')
        local left,top,right,bottom
        return function(x,y,w,h)
            if not x or w<=0 or h<=0 then
                if left then mp.disable_key_bindings(section);left=nil end
                return
            end
            local l,t,r,b=math.floor(x),math.floor(y),math.ceil(x+w),math.ceil(y+h)
            if l==left and t==top and r==right and b==bottom then return end
            mp.set_mouse_area(l,t,r,b,section)
            if not left then mp.enable_key_bindings(section) end
            left,top,right,bottom=l,t,r,b
        end
    end
    return M
end
