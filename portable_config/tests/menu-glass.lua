-- Run: mpv.com --no-config --idle=yes --vo=null --script=portable_config/tests/menu-glass.lua
-- Model mpv's filename-based parsed-shader cache, not just files on disk.
local real_mp=mp
local directory=debug.getinfo(1,'S').source:sub(2):match('^(.*[/\\])') or './'
local pid=real_mp.get_property_number('pid')
local state={vo='gpu-next',list={'user-shader.glsl'},cache={},files={},writes=0}
local function read(path)
    local file=assert(io.open(path,'rb'));local source=file:read('*a');file:close();return source
end
local glass,shutdown
local function tests()
    _G.mp={log=real_mp.log,msg=real_mp.msg,
        get_property=function() return state.vo end,
        get_property_number=function(name,default) return name=='pid' and pid or default end,
        get_property_native=function() return state.list end,
        set_property_native=function(_,list)
            state.list=list;state.writes=state.writes+1
            for _,path in ipairs(list) do
                if path~='user-shader.glsl' then
                    state.files[path]=true
                    state.cache[path]=state.cache[path] or read(path)
                    state.rendered=state.cache[path]
                end
            end
            return true
        end,
        register_event=function(_,callback) shutdown=callback end}
    glass=assert(loadfile(directory..'../script-modules/viewer-menu-glass.lua'))()
    local d={w=1800,h=1100,ml=154,mr=155,mt=96,mb=72}
    local layout={x=0,y=100,w=552,h=984,s=2}
    local first
    for i,x in ipairs({1000,700,80,900,200,1100,1000,80}) do
        glass.hide();layout.x=x;glass.show(layout,d)
        assert(#state.list==2 and state.list[1]=='user-shader.glsl')
        local expected=string.format('vec2 center = vec2(%.9f, %.9f);',x-154+276,100-96+492)
        assert(state.rendered:find(expected,1,true),'Renderer reused coordinates from a different menu position')
        local path=state.list[2]
        assert(state.rendered==read(path),'An existing shader file was overwritten')
        if i==1 then first=path elseif i==7 then assert(path==first,'Identical geometry should reuse its immutable source') end
        local writes=state.writes;glass.show(layout,d);assert(state.writes==writes)
    end
    local count=0;for _ in pairs(state.files) do count=count+1 end;assert(count==6)
    print('PASS eight menu positions match cached shader coordinates; repeated geometry is reused')
    layout.h=500;glass.show(layout,d)
    assert(state.rendered:find('250.000000000',1,true))
    state.vo='null';glass.show(layout,d)
    assert(#state.list==1 and state.list[1]=='user-shader.glsl')
    shutdown();shutdown=nil
    for path in pairs(state.files) do local file=io.open(path,'rb');if file then file:close();error('Temporary shader not removed: '..path) end end
    print('PASS resized menu, backend fallback, user shader preservation and file cleanup')
end
local ok,err=xpcall(tests,debug.traceback)
if shutdown then pcall(shutdown) end
_G.mp=real_mp
if not ok then real_mp.msg.error(err) end
real_mp.commandv('quit',ok and '0' or '1')
