-- Atomic geometry updates must reuse one shader and preserve unrelated options.
local real=mp
local base=mp.get_property('working-directory')..'/portable_config/'
local shader=base..'shaders/viewer-menu-glass.glsl'
local state={list={'user.glsl'},opts={['user/exposure']='1.2'},preserve=true,writes=0}
local shutdown
local ok,err=xpcall(function()
    _G.mp={msg=real.msg,
        find_config_file=function() return shader end,
        get_property=function() return 'gpu-next' end,
        get_property_number=function(_,default) return default end,
        get_property_native=function(name,default)
            if name=='glsl-shaders' then return state.list end
            if name=='glsl-shader-opts' then return state.opts end
            if name=='interpolation-preserve' then return state.preserve end
            return default
        end,
        set_property_native=function(name,value)
            if name=='glsl-shaders' then state.list=value;state.writes=state.writes+1
            elseif name=='glsl-shader-opts' then state.opts=value
            elseif name=='interpolation-preserve' then state.preserve=value end
            return true
        end,
        register_event=function(_,cb) shutdown=cb end}
    local glass=assert(loadfile(base..'script-modules/viewer-menu-glass.lua'))()
    local d={w=1800,h=1100,ml=154,mr=155,mt=96,mb=72}
    local l={x=0,y=100,w=552,h=984,s=2}
    for _,x in ipairs({1000,700,80,900,200,1100,1000,80}) do
        l.x=x;glass.show({l},d)
        assert(math.abs(tonumber(state.opts['viewer-menu-glass/center_x'])-(x-154+276)/1491)<1e-9)
        assert(state.opts['viewer-menu-glass/enabled']=='1')
        assert(state.preserve==false)
    end
    assert(state.writes==1 and #state.list==2,'Menu reposition recompiled shaders')
    local child={x=700,y=140,w=400,h=500,s=2}
    glass.show({l,child},d)
    assert(state.opts['viewer-menu-glass/panel_count']=='2')
    assert(math.abs(tonumber(state.opts['viewer-menu-glass/center_x2'])-(700-154+200)/1491)<1e-9)
    assert(state.opts['user/exposure']=='1.2','Unrelated shader setting lost')
    glass.hide();assert(state.opts['viewer-menu-glass/enabled']=='0' and state.preserve==true)
    glass.show({l},d);assert(state.writes==1);shutdown()
end,debug.traceback)
_G.mp=real
if ok then print('PASS atomic menu geometry, one shader, restore and user option preservation') else real.msg.error(err) end
real.add_timeout(.5,function() real.commandv('quit',ok and 0 or 1) end)
