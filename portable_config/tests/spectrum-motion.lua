-- Compare every captured frame at the same time before/after a zoom roundtrip.
local real,ffi=mp,require 'ffi'
local base=mp.get_property('working-directory')..'/portable_config/'
local utils=require 'mp.utils'
local out=base..'cache/spectrum-motion/'
local spectrum=assert(loadfile(base..'script-modules/viewer-audio-spectrum.lua'))()
local fake=setmetatable({},{__index=real});local pixels
fake.find_config_file=function(name) return base..name end
fake.commandv=function(...)
    local a={...}
    if a[1]=='overlay-add' and a[2]==45 then
        local ptr=ffi.cast('const char *',ffi.cast('uintptr_t',tonumber(a[5]:sub(2))))
        pixels=ffi.string(ptr,a[8]*a[9]*4)
    end
end
_G.mp=fake
local art=assert(loadfile(base..'script-modules/viewer-audio-art.lua'))()
_G.mp=real
local phase,case=0,1;local spans={15,7,1};local bounds={x=0,y=0,w=832,h=316,s=1}
local render_times={}
local function capture(name)
    _G.mp=fake
    local step=2*spectrum.span/bounds.w
    local anchor=spectrum.span+math.floor((4-spectrum.span)/step)*step
    for i=0,7 do
        local position=anchor+i*step/4
        local started=real.get_time()
        art.spectrum(spectrum.visible(position),position,bounds,spectrum.revision,spectrum.span,spectrum.rate)
        render_times[#render_times+1]=(real.get_time()-started)*1000
        local file=assert(io.open(out..name..'-'..i..'.bgra','wb'));file:write(pixels);file:close()
    end
    _G.mp=real
end
mp.register_event('file-loaded',function()
    spectrum.set({path=mp.get_property('path'),duration=mp.get_property_number('duration')})
    mp.add_periodic_timer(.05,function()
        local ok,err=xpcall(function()
            spectrum.ensure(4,nil,nil,bounds)
            if spectrum.refining(4) then return end
            local span=spans[case]
            if phase==0 then
                capture('initial-'..span);spectrum.zoom((span==1 and 15 or 1)-spectrum.span);phase=1
            elseif phase==1 then spectrum.zoom(span-spectrum.span);phase=2
            elseif phase==2 then
                capture('roundtrip-'..span)
                local status=spectrum.status(4);status.render_ms=render_times
                local file=assert(io.open(out..'status.json','wb'));file:write(utils.format_json(status));file:close()
                print('PASS captured 16 moving frames across +/-'..span..' zoom roundtrip')
                case=case+1
                if spans[case] then spectrum.zoom(spans[case]-spectrum.span);phase=0
                else art.clear();phase=3;mp.commandv('quit',0) end
            end
        end,debug.traceback)
        if not ok then mp.msg.error(err);mp.commandv('quit',1) end
    end)
end)
mp.add_timeout(20,function() mp.msg.error('Motion fixture timeout');mp.commandv('quit',1) end)
