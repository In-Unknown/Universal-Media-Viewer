-- Continuous bounded trajectories. Wheel impulses add; a new event never
-- replaces an unfinished animation or changes the displayed position at once.
local M={}
local function clamp(v,a,b) return math.max(a,math.min(b,v)) end
local display_hz=mp.get_property_number('display-fps',60)
local animation_hz=mp.get_property_number('user-data/viewer/animation-hz')
mp.observe_property('display-fps','number',function(_,hz) display_hz=hz end)
mp.observe_property('user-data/viewer/animation-hz','number',function(_,hz) animation_hz=hz end)
function M.rate()
    local hz=animation_hz or display_hz or 60
    return hz>=20 and hz<=500 and hz or 60
end
function M.new(value,duration)
    local a={value=value or 0,target=value or 0,base=value or 0,steps={},duration=duration or .22,min=0,max=math.huge}
    function a:reset(v)
        self.value=v;self.target=v;self.base=v;self.steps={}
    end
    function a:limit(lo,hi)
        self.min=lo;self.max=math.max(lo,hi)
        if self.target<lo or self.target>self.max or self.value<lo or self.value>self.max then
            self:reset(clamp(self.target,lo,self.max))
        end
    end
    function a:by(delta,now)
        local target=clamp(self.target+delta,self.min,self.max)
        if target==self.target then return end
        self.steps[#self.steps+1]={at=now or mp.get_time(),delta=target-self.target}
        self.target=target
    end
    function a:to(v,now) self:by(v-self.target,now) end
    function a:moving() return #self.steps>0 end
    function a:update(now)
        local old=self.value;now=now or mp.get_time()
        while self.steps[1] and now-self.steps[1].at>=self.duration do
            self.base=self.base+self.steps[1].delta;table.remove(self.steps,1)
        end
        local value=self.base
        for _,step in ipairs(self.steps) do
            local t=clamp((now-step.at)/self.duration,0,1)
            value=value+step.delta*t*t*t*(10+t*(-15+6*t))
        end
        self.value=#self.steps==0 and self.target or clamp(value,self.min,self.max)
        return self.value~=old
    end
    return a
end
local leased=false
local owner=mp.get_script_name()..tostring(M)
function M.present(moving)
    moving=not not moving
    if leased==moving then return end
    leased=moving
    mp.commandv('script-message-to','viewer_animation','motion',owner,moving and 'yes' or 'no')
end
-- Keep deadlines on a display-rate grid. A late callback must not shift all
-- subsequent frames; skip missed slots rather than burst-rendering stale ones.
function M.clock(callback)
    local timer,deadline,running
    local clock={}
    function clock.stop() running=false;timer:kill() end
    local function tick()
        if not running then return end
        local interval=1/M.rate()
        callback(mp.get_time())
        if not running then return end
        deadline=deadline+interval
        local now=mp.get_time()
        if deadline<=now then deadline=deadline+(math.floor((now-deadline)/interval)+1)*interval end
        timer.timeout=math.max(.001,deadline-now);timer:resume()
    end
    timer=mp.add_timeout(1/M.rate(),tick);timer:kill()
    function clock.wake()
        if running then return end
        running=true;local interval=1/M.rate();deadline=mp.get_time()+interval
        timer.timeout=interval;timer:resume()
    end
    return clock
end
function M.loop(callback)
    local clock
    clock=M.clock(function(now)
        if not callback(now) then clock.stop();M.present(false) end
    end)
    return {wake=function() M.present(true);clock.wake() end,
        stop=function() clock.stop();M.present(false) end}
end
mp.register_event('shutdown',function() M.present(false) end)
return M
