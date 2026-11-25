-- Close empty windows, including pseudo-gui / command-line idle overrides.
local options={allow_idle=false}
require('mp.options').read_options(options,'viewer_lifecycle')
if options.allow_idle then return end
local pending
local function check()
    if pending then pending:kill();pending=nil end
    if not mp.get_property_native('idle-active',false) then return end
    pending=mp.add_timeout(.8,function()
        pending=nil
        if not mp.get_property_native('idle-active',false) then return end
        if mp.get_property_native('user-data/viewer/native-dialog-open',false) then check();return end
        if mp.get_property_native('user-data/viewer/load-error-visible',false) then check();return end
        mp.commandv('quit')
    end)
end
mp.observe_property('idle-active','bool',check)
mp.observe_property('user-data/viewer/native-dialog-open','bool',check)
