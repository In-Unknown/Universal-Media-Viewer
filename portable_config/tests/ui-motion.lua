-- Temporal invariants, independent of display rate and rendering cost.
local msg=require 'mp.msg'
local motion=assert(loadfile(mp.find_config_file('script-modules/viewer-motion.lua')))()
local ok,err=pcall(function()
    local a=motion.new(0,.22);a:limit(0,1000);a:by(100,0)
    assert(a.value==0,'input must not jump the display')
    a:update(.11);assert(math.abs(a.value-50)<1e-8)
    local before=a.value;a:by(100,.11);a:update(.11)
    assert(a.value==before,'next wheel impulse must preserve continuity')
    a:update(.22);assert(math.abs(a.value-150)<1e-8)
    a:update(.33);assert(a.value==200 and not a:moving())
    a:by(-500,.4);a:update(.51);assert(a.value>0 and a.value<200)
    a:update(.7);assert(a.value==0 and a.target==0)
    a:by(100,.8);a:update(.85);a:reset(17);a:update(2)
    assert(a.value==17 and not a:moving(),'reset must cancel pending input')
    a:by(200,2);a:limit(0,80);a:update(3)
    assert(a.value==80 and a.target==80,'shrinking viewport must clamp motion')
    for _,hz in ipairs({30,60,120,144}) do
        local b=motion.new(0,.22);b:by(100,0)
        for i=0,math.floor(.15*hz) do b:update(i/hz) end
        b:update(.15)
        local c=motion.new(0,.22);c:by(100,0);c:update(.15)
        assert(math.abs(b.value-c.value)<1e-10,'trajectory depends on frame count')
    end
end)
if not ok then msg.error(err) else msg.info('PASS UI motion invariants') end
mp.add_timeout(.1,function() mp.commandv('quit',ok and 0 or 1) end)
