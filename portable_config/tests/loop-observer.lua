local starts,loads=0,0
local function publish()
    mp.set_property_native('user-data/viewer/loop-probe',{starts=starts,loads=loads})
end
mp.register_event('start-file',function() starts=starts+1;publish() end)
mp.register_event('file-loaded',function() loads=loads+1;publish() end)
