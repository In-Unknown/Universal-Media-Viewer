-- One owner for temporary manual-redraw headroom, shared by image camera and UI.
-- Real video playback retains its original timing; vsync still paces the GPU.
local owners={}
local saved,applied
local function update()
    local mode=mp.get_property_native('user-data/viewer/mode')
    local wanted=next(owners) and (mode=='image' or mode=='audio' or mp.get_property_native('pause',false))
    if wanted and saved==nil then
        saved=mp.get_property_number('display-fps-override',0)
        local hz=mp.get_property_number('display-fps',60)
        if hz<20 or hz>500 then hz=60 end
        mp.set_property_number('user-data/viewer/animation-hz',hz)
        applied=math.min(1000,math.max(240,hz*4))
        mp.set_property_number('display-fps-override',applied)
    elseif not wanted and saved~=nil then
        if mp.get_property_number('display-fps-override',0)==applied then
            mp.set_property_number('display-fps-override',saved)
        end
        saved,applied=nil,nil
        mp.set_property_native('user-data/viewer/animation-hz',nil)
    end
end
mp.register_script_message('motion',function(owner,value)
    owners[owner]=value=='yes' or nil;update()
end)
mp.observe_property('pause','bool',update)
mp.observe_property('user-data/viewer/mode','native',update)
mp.register_event('shutdown',function() owners={};update() end)
