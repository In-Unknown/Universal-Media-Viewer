local utils=require 'mp.utils'
local clock={};local rows={}
local function sync() clock.position=mp.get_property_number('time-pos',0);clock.at=mp.get_time();clock.paused=mp.get_property_native('pause',true);clock.speed=mp.get_property_number('speed',1) end
for _,p in ipairs({'time-pos','pause','speed','play-direction'}) do mp.observe_property(p,'native',sync) end
sync()
mp.add_periodic_timer(1/60,function()
 local now=mp.get_time();if not clock.paused then rows[#rows+1]={now,clock.position+math.min(.25,math.max(0,now-clock.at))*clock.speed} end
end)
mp.add_timeout(2.5,function() mp.set_property_native('user-data/clock-probe',rows) end)
