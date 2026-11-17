-- Exercise actual scheduling/coverage logic with a slow full scan and a seek.
local real,utils=mp,require 'mp.utils'
local base=mp.get_property('working-directory')..'/portable_config/'
local source=base..'cache/health-priority-'..utils.getpid()..'.mp4'
local f=assert(io.open(source,'wb'));f:write('fixture');f:close()
local events,commands,paths,latest,position={},{},{},nil,0
local fake=setmetatable({},{__index=real})
fake.find_config_file=function(n) return base..n end
fake.register_event=function(n,fn) events[n]=fn end
fake.get_property=function(n,d) return n=='path' and source or real.get_property(n,d) end
fake.get_property_number=function(n,d) if n=='duration' then return 100 elseif n=='time-pos' then return position end;return real.get_property_number(n,d) end
fake.get_property_native=function(n,d) if n=='user-data/viewer/mode' then return 'video' end;return real.get_property_native(n,d) end
fake.set_property_native=function(n,v) if n=='user-data/viewer/decode-health' then latest=v end end
fake.abort_async_command=function() end
fake.command_native_async=function(c,callback)
    commands[#commands+1]=c.args;paths[#paths+1]=c.args[3]
    local out=assert(io.open(c.args[3],'wb'))
    if #c.args==4 then out:write('{"type":"progress","from":0,"until":1,"frames":30}\n')
    else
        out:write('{"type":"frame","pts":70,"duration":0.04,"flags":2,"severity":0.85}\n')
        out:write('{"type":"complete","from":65,"until":85,"frames":600,"errors":1,"read_error":0}\n')
        real.add_timeout(.02,function() callback(true,{status=0}) end)
    end
    out:close();return #commands
end
_G.mp=fake
local done=false
local function finish(ok,err)
    if done then return end;done=true
    if events['start-file'] then events['start-file']() end
    _G.mp=real;os.remove(source);for _,p in ipairs(paths) do os.remove(p) end
    if ok then print('PASS seek prioritizes 65..85s before full scan; coverage merges; covered seeks reuse results') else real.msg.error(err) end
    real.add_timeout(.5,function() real.commandv('quit',ok and 0 or 1) end)
end
local ok,err=pcall(function() assert(loadfile(base..'scripts/viewer-decode-health.lua'))();events['start-file']();events['file-loaded']() end)
if not ok then finish(false,err);return end
real.add_timeout(.4,function() position=70;events.seek() end)
real.add_timeout(.8,function()
    local ok,err=pcall(function()
        assert(#commands==2,'Nearby scan not started independently')
        assert(tonumber(commands[2][4])==65 and tonumber(commands[2][5])==20)
        assert(latest.scanned==1 and #latest.coverage==2,'Full scan unexpectedly replaced by nearby scan')
        assert(latest.coverage[2][1]==.65 and latest.coverage[2][2]==.85)
        assert(latest.runs[1][4]==2,'Nearby error details lost')
        position=71;events.seek()
    end)
    if not ok then finish(false,err) end
end)
real.add_timeout(1.1,function() finish(#commands==2,'Covered region decoded again') end)
