local utils=require 'mp.utils'
local spectrum=assert(loadfile(mp.get_property('working-directory')..'/portable_config/script-modules/viewer-audio-spectrum.lua'))()
local timer
mp.register_event('file-loaded',function()
    spectrum.set({path=mp.get_property('path'),duration=mp.get_property_number('duration')})
    timer=mp.add_periodic_timer(.1,function()
        spectrum.ensure(3)
        local tile=spectrum.visible(3)[1]
        if tile then
            timer:kill()
            local ok,err=pcall(function()
                assert(#tile.levels>=190,'Missing real RMS samples')
                assert(tile.levels[20]==-math.huge,'Silence must be negative infinity')
                assert(math.abs(tile.levels[150]+21.074)<.1,'Sine RMS must be -21.07 dBFS')
                assert(math.abs(#tile.levels*tile.level_step-6)<.05,'Time axis drift')
                print('PASS RMS: silence=-infinity; sine=-21.07 dBFS; aligned sample times')
            end)
            if not ok then mp.msg.error(err) end
            mp.add_timeout(.5,function() mp.commandv('quit',ok and 0 or 1) end)
        end
    end)
end)
mp.add_timeout(15,function() mp.msg.error('RMS tile timeout');mp.commandv('quit',1) end)
