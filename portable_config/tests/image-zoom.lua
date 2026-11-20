-- Run: mpv.com --no-config --idle=yes --vo=null --script=portable_config/tests/image-zoom.lua
-- Deterministic motion and camera tests; rendered pixels are checked by image-zoom-render.py.
local real_mp=mp
local directory=debug.getinfo(1,'S').source:sub(2):match('^(.*[/\\])') or './'
local module=directory..'../script-modules/viewer-image-zoom.lua'
local function near(a,b,epsilon) assert(math.abs(a-b)<(epsilon or 1e-8),string.format('%g != %g',a,b)) end
local backend='gpu-next'
local function copy(v)
    if type(v)~='table' then return v end
    local r={};for k,x in pairs(v) do r[k]=copy(x) end;return r
end
local function setup()
    local s={time=0,writes={},commands=0,events={},p={
        ['current-vo']=backend,['video-out-params']={dw=1600,dh=1000,rotate=0},
        ['glsl-shaders']={'user.glsl'},['glsl-shader-opts']={['user/strength']='0.7'},
        ['user-data/viewer/debug-info']=true,['video-aspect-override']=-1,['video-unscaled']='no',
        ['screenshot-sw']='no',['interpolation-preserve']='yes',['video-scale-x']=1,['video-scale-y']=1,
        ['display-fps']=60,['display-fps-override']=0,
        ['video-zoom']=0,['video-pan-x']=0,['video-pan-y']=0,['video-align-x']=0,['video-align-y']=0,
        ['video-margin-ratio-top']=96/900,['video-margin-ratio-bottom']=72/900}}
    _G.mp={log=real_mp.log,get_time=function() return s.time end,
        find_config_file=function(path) return directory..'../'..path end,
        get_property=function(k,default) local v=s.p[k];return v~=nil and tostring(v) or default end,
        get_property_native=function(k,default) return copy(s.p[k] or default) end,
        set_property_native=function(k,v) s.p[k]=copy(v);s.writes[#s.writes+1]=k end,
        set_property=function(k,v)
            local a,b=tostring(v):match('^(%d+):(%d+)$')
            s.p[k]=a and tonumber(a)/tonumber(b) or tonumber(v) or v
        end,
        observe_property=function() end,
        get_property_number=function(k,default) return s.p[k] or default end,
        set_property_number=function(k,v) s.p[k]=v;s.writes[#s.writes+1]=k end,
        command=function(command)
            s.commands=s.commands+1
            for k,v in command:gmatch('set ([%w-]+) ([%d.e+-]+)') do s.p[k]=tonumber(v) end
        end,
        add_periodic_timer=function(interval,fn)
            local timer={active=true,fn=fn,interval=interval};function timer:kill() self.active=false end
            s.timer=timer;return timer
        end,
        register_event=function(name,fn) local old=s.events[name]
            s.events[name]=function() if old then old() end;fn() end
        end}
    s.zoom=assert(loadfile(module))()
    function s.step(dt)
        s.time=s.time+dt
        if s.timer and s.timer.active then s.timer.fn() end
    end
    function s.geometry()
        if backend=='gpu-next' then
            local p=s.p['user-data/viewer/image-view'];return p.x,p.y,p.w,p.h
        end
        local w,h=1171.2*2^s.p['video-zoom'],732*2^s.p['video-zoom']
        local cx=600+s.p['video-align-x']*(1200-w)/2+s.p['video-pan-x']*w
        local cy=462+s.p['video-align-y']*(732-h)/2+s.p['video-pan-y']*h
        return cx,cy,w,h
    end
    s.d={w=1200,h=900,ml=14.4,mr=14.4,mt=96,mb=72}
    s.mouse={x=300,y=280,hover=true}
    s.zoom.start(true,s.d);s.writes={}
    function s.value() return backend=='gpu-next' and s.p['user-data/viewer/image-view'].z or s.p['video-zoom'] end
    function s.wheel(amount) s.zoom.by(amount,s.d,s.mouse) end
    return s
end
local function tests()
    local s=setup()
    s.wheel(.16);near(s.value(),0)
    s.step(.06-2e-5);local zm=s.value()
    s.step(1e-5);local z0=s.value()
    s.step(1e-5);local z1=s.value()
    s.wheel(.16);near(s.value(),z1)
    s.step(1e-5);local z2=s.value()
    s.step(1e-5);local z3=s.value()
    near((z1-z0)/1e-5,(z2-z1)/1e-5,.01)
    near((z1-2*z0+zm)/1e-10,(z3-2*z2+z1)/1e-10,.1)
    assert(z1>0 and z1<.16)
    print('PASS new input preserves position, velocity and acceleration')

    local initial_x=(300-600)/1171.2;local initial_y=(280-462)/732
    -- Simulate delayed/rounded OSD feedback: repeated input must not consume it.
    s.d.ml=-100;s.d.mr=-300;s.d.mt=-200;s.d.mb=-500
    for i=1,20 do
        s.wheel(.16)
        for j=1,5 do
            s.step(1/120)
            local cx,cy,w,h=s.geometry()
            near(cx+initial_x*w,300,1e-6);near(cy+initial_y*h,280,1e-6)
        end
    end
    if backend=='gpu-next' then
        assert(s.p['video-zoom']==0 and s.p['video-pan-x']==0 and s.p['video-pan-y']==0)
        assert(s.commands==0,'GPU path must never change native crop/pan')
        for _,k in ipairs(s.writes) do assert(k=='glsl-shader-opts' or k=='user-data/viewer/image-view' or k=='display-fps-override') end
        near(s.p['display-fps-override'],240)
    else
        assert(s.commands==1,'Fixed-pointer scrolling must not rewrite pan/alignment')
        for _,k in ipairs(s.writes) do assert(k=='video-zoom') end
    end
    s.step(.8);near(s.value(),3.52)
    assert(not s.timer.active)
    near(s.p['display-fps-override'],0)
    s.wheel(.16);s.step(.8);near(s.value(),3.68)
    local cx,cy,w,h=s.geometry();near(cx+initial_x*w,300,1e-6);near(cy+initial_y*h,280,1e-6)
    print('PASS stable anchor across rapid input and separate settled gestures')

    s.mouse={x=800,y=500,hover=true}
    local beforex,beforey,beforew,beforeh=s.geometry()
    local anchorx,anchory=(800-beforex)/beforew,(500-beforey)/beforeh
    s.wheel(-.16)
    local afterx,aftery=s.geometry();near(afterx,beforex,1e-6);near(aftery,beforey,1e-6)
    for i=1,60 do
        s.step(1/120)
        local x,y,width,height=s.geometry()
        near(x+anchorx*width,800,1e-6);near(y+anchory*height,500,1e-6)
    end
    print('PASS pointer relocation preserves the submitted frame and new anchor')

    s.wheel(-.16);s.step(.025);s.wheel(.16);s.step(.8);near(s.value(),3.52)
    s.wheel(100);s.step(1);near(s.value(),backend=='gpu-next' and 7+math.log(1000/732)/math.log(2) or 6)
    s.wheel(-100);s.step(1);near(s.value(),-4)
    s.wheel(.16);s.step(.02);s.zoom.cancel()
    local stopped=s.value();s.step(1);near(s.value(),stopped)
    near(s.p['display-fps-override'],0)
    for _,event in ipairs({'start-file','end-file','shutdown'}) do
        s.wheel(.16);s.events[event]();assert(not s.timer.active)
        near(s.p['display-fps-override'],0);s.zoom.start(true,s.d)
    end
    if backend=='gpu-next' then
        local state=setup();state.wheel(.8);state.step(.4)
        local x,y=state.geometry();local pose=state.zoom.drag_begin(state.d)
        state.zoom.drag_to(pose,140,60)
        local px,py=state.geometry();near(px-x,140);near(py-y,60)
        state.zoom.start(false)
        assert(#state.p['glsl-shaders']==1 and state.p['glsl-shaders'][1]=='user.glsl')
        assert(state.p['glsl-shader-opts']['user/strength']=='0.7')
        assert(state.p['glsl-shader-opts']['viewer-image-transform/center_x']==nil)
        near(state.p['video-aspect-override'],-1)
        near(state.p['video-scale-x'],1);near(state.p['video-scale-y'],1)
        assert(state.p['screenshot-sw']=='no')
        assert(state.p['interpolation-preserve']=='yes')
        print('PASS drag, shader/option preservation and native capture restoration')
        for _,hz in ipairs({60,120,144,165,240,360}) do
            state=setup();state.p['display-fps']=hz;state.p['display-fps-override']=hz
            state.wheel(.16)
            near(state.timer.interval,1/hz)
            near(state.p['display-fps-override'],math.min(1000,math.max(240,hz*4)))
            state.wheel(.16);state.step(.4)
            near(state.p['display-fps-override'],hz)
            state.wheel(.16);state.zoom.start(false)
            near(state.p['display-fps-override'],hz)
        end
        state=setup();state.wheel(.16)
        state.p['glsl-shader-opts']['other/strength']='0.25'
        state.step(.1)
        assert(state.p['glsl-shader-opts']['other/strength']=='0.25')
        state.zoom.reset();state.step(.5);near(state.value(),0)
        near(tonumber(state.p['glsl-shader-opts']['viewer-image-transform/center_x']),.5)
        near(state.p['display-fps-override'],0)
        print('PASS display-paced timer at 60-360 Hz, exact override restoration, reset and external shader options')
    end
    print('PASS reversal, limits, cancellation and lifecycle cleanup')

    local function cadence(dt)
        local test=setup();test.wheel(.16)
        while test.time+dt<.2 do test.step(dt) end
        test.step(.2-test.time)
        return test.value()
    end
    near(cadence(1/60),cadence(1/144),1e-10)
    print('PASS elapsed-time integration is independent of timer cadence')

    for _,gap in ipairs({.03,.06,.10,.15}) do
        local test=setup();local next_event=0;local low,high=math.huge,0
        for i=1,1500 do
            if test.time>=next_event-1e-9 then test.wheel(.01);next_event=next_event+gap end
            local previous=test.value();test.step(.001)
            if test.time>.9 then
                local speed=(test.value()-previous)/.001
                low=math.min(low,speed);high=math.max(high,speed)
            end
        end
        local ripple=(high-low)/(.01/gap)
        assert(ripple<.08,'Discrete wheel input still produces strong speed pulses')
        print(string.format('PASS %d ms wheel cadence: %.2f%% steady speed ripple',gap*1000,ripple*100))
    end
    local test=setup();test.wheel(.16);test.step(.12);test.wheel(.16)
    test.step(.16);assert(test.timer.active and test.value()<.32)
    test.step(.120001);near(test.value(),.32);assert(not test.timer.active)
    print('PASS overlapping input continues through the first endpoint and stops 280 ms after the last event')

    if backend=='gpu-next' then for _,case in ipairs({
        {w=4000,h=1000,aspect=16/9,height=1000,x='left'},
        {w=1000,h=4000,aspect=9/16,height=1000*16/9,y='top'},
        {w=1600,h=900,aspect=16/9},
    }) do
        local image=setup()
        image.p['video-out-params']={dw=case.w,dh=case.h,rotate=0}
        image.zoom.start(true,image.d)
        local aspect,height,maxw,maxh=image.zoom.window_fit()
        near(aspect,case.aspect)
        if case.height then near(height,case.height) else assert(height==nil) end
        if case.x then near(image.p['glsl-shader-opts']['viewer-image-transform/center_x'],
            image.p['user-data/viewer/image-view'].w/(2*image.p['user-data/viewer/image-view'].width))
        elseif case.y then
            local pose=image.p['user-data/viewer/image-view']
            near(image.p['glsl-shader-opts']['viewer-image-transform/center_y'],pose.h/(2*pose.height))
        else
            near(image.p['glsl-shader-opts']['viewer-image-transform/center_x'],.5)
            near(image.p['glsl-shader-opts']['viewer-image-transform/center_y'],.5)
        end
        assert((maxw==.70 and maxh==.80) or (maxw==nil and maxh==nil))
    end end
    print('PASS wide/tall image caps, native-size window targets and left/top initial alignment')
    if backend=='gpu-next' then
        local large=setup()
        large.p['video-out-params']={dw=65536,dh=32768,rotate=0}
        large.zoom.start(true,large.d)
        assert(large.zoom.actual_size())
        local _,_,w,h=large.geometry();near(w,65536);near(h,32768)
        large.wheel(100);large.step(1)
        _,_,w,h=large.geometry();assert(w/65536>=128-1e-8)
        print('PASS 64K source reaches exact 100% and at least 12800%')
    end
end
local ok,err=xpcall(function()
    for _,vo in ipairs({'gpu-next','gpu'}) do backend=vo;print('BACKEND '..vo);tests() end
end,debug.traceback)
_G.mp=real_mp
if not ok then real_mp.msg.error(err) end
real_mp.commandv('quit',ok and '0' or '1')
