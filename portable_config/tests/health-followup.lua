local real=mp
local base=mp.get_property('working-directory')..'/portable_config/'
local ok,err=xpcall(function()
    local health=assert(loadfile(base..'script-modules/viewer-health-colors.lua'))()
    for _,status in ipairs({'unknown','scanning','complete','unavailable'}) do
        health.data={status=status,runs={}}
        assert(health.describe(.5)=='','Non-error tooltip must contain time only')
    end
    health.data={coverage={{.1,.3},{.6,.8}},runs={{.4,.5,.85,6}}}
    local detail=health.describe(.45)
    assert(detail:find('参考帧缺失',1,true) and detail:find('错误掩蔽',1,true),detail)
    local gaps=health.unchecked(.2,.9)
    assert(#gaps==2 and gaps[1][1]==.3 and gaps[1][2]==.6 and gaps[2][1]==.8 and gaps[2][2]==.9)
    print('PASS detailed errors, time-only normal tooltip, precise unchecked intervals')
end,debug.traceback)
if not ok then real.msg.error(err) end
real.add_timeout(.5,function() real.commandv('quit',ok and 0 or 1) end)
