local real=mp
local base=real.get_property('working-directory')..'/portable_config/'
local now,shade,callbacks,pending=1,255,0,nil
local paused=false
local fake=setmetatable({},{__index=real})
fake.get_time=function() return now end
fake.get_property_native=function(name,default) if name=='pause' then return paused end;return default end
fake.get_property_number=function(_,default) return default end
fake.register_event=function() end
fake.observe_property=function(_,_,cb) cb(nil,{w=100,h=100}) end
fake.command_native_async=function(_,cb) pending=cb;return 1 end
_G.mp=fake
local ok,err=xpcall(function()
    local contrast=assert(loadfile(base..'script-modules/viewer-contrast.lua'))()
    local function sample()
        contrast.sample(true,function() callbacks=callbacks+1 end)
        if pending then local cb=pending;pending=nil;cb(true,{format='bgr0',w=1,h=1,stride=4,data=string.char(shade,shade,shade,0)}) end
    end
    local function strength()
        local tags=contrast.tags(50,50,20,'FFFFFF')
        return 255-(tonumber(tags:match('3a&H(%x%x)'),16) or 255)
    end
    sample();local a=strength();now=1.1;local b=strength();now=1.35;local c=strength()
    assert(a<b and b<c and a<100,'Bright backdrop shadow must ease in')
    assert(c<=164,'Shadow alpha must remain below the diffuse opacity cap')
    local tags=contrast.tags(50,50,20,'FFFFFF')
    assert(tonumber(tags:match('blur([%d.]+)'))>=8,'Shadow must spread beyond the glyph outline')
    now=1.7;sample();assert(callbacks==1,'Unchanged samples restarted the transition')
    shade=0;now=2.4;sample();local d=strength();now=2.5;local e=strength();now=2.75;local f=strength()
    assert(d>=e and e>f and f<10,'Dark backdrop shadow must ease out')
    paused=true;now=3.1;sample();local count=callbacks;now=4;sample();assert(callbacks==count)
    print('PASS adaptive shadow easing, unchanged frame reuse, paused sampling')
    local grid={};for i=0,191 do grid[i]=1 end
    local before=callbacks
    for _=1,30 do
        now=now+1;contrast.sample(true,function() callbacks=callbacks+1 end,grid)
        assert(not pending,'Static audio background requested a screenshot')
    end
    assert(callbacks==before+1,'Static grid repeatedly invalidated contrast')
    local dark={};for i=0,191 do dark[i]=0 end
    contrast.sample(true,function() callbacks=callbacks+1 end,dark)
    assert(callbacks==before+2 and not pending,'New audio theme was not adopted')
    print('PASS static audio contrast without GPU readback, track replacement')
end,debug.traceback)
_G.mp=real
if not ok then real.msg.error(err) end
-- Let Windows' bundled media-control script finish its startup before quitting.
real.add_timeout(.5,function() real.commandv('quit',ok and 0 or 1) end)
