-- A completed helper may leave several read budgets of evidence. Never lose its tail.
local real,utils=mp,require 'mp.utils'
local base=mp.get_property('working-directory')..'/portable_config/'
local file=base..'cache/health-reader-'..utils.getpid()..'.mp4'
local f=assert(io.open(file,'wb'));f:write('fixture');f:close()
local events,latest,started={},nil,0
local function finish(ok,why)
    _G.mp=real;os.remove(file)
    if ok then print('PASS health evidence > 256 KiB fully drained; zero-frame stream unavailable') else real.msg.error(why) end
    real.commandv('quit',ok and 0 or 1)
end
local fake=setmetatable({}, {__index=real})
fake.find_config_file=function(name) return base..name end
fake.register_event=function(name,fn) events[name]=fn end
fake.get_property=function(name,default) if name=='path' then return file end;return real.get_property(name,default) end
fake.get_property_native=function(name,default) if name=='user-data/viewer/mode' then return 'video' end;return real.get_property_native(name,default) end
fake.get_property_number=function(name,default) if name=='duration' then return 100 end;return real.get_property_number(name,default) end
fake.set_property_native=function(name,value) if name=='user-data/viewer/decode-health' then latest=value end end
fake.command_native_async=function(command,callback)
    local out=assert(io.open(command.args[3],'wb'));started=started+1
    if started==1 then
        for i=1,8000 do out:write(string.format('{"type":"frame","pts":%g,"duration":0.01,"flags":4,"severity":0.5}\n',i/100)) end
        out:write('{"type":"frame","pts":99,"duration":1,"flags":4,"severity":1}\n')
        out:write('{"type":"complete","until":100,"frames":10000,"errors":8001,"unplaced":0,"read_error":0}\n')
    else out:write('{"type":"complete","until":0,"frames":0,"errors":0,"unplaced":0,"read_error":0}\n') end
    out:close();real.add_timeout(.01,function() callback(true,{status=0}) end);return started
end
_G.mp=fake
local ok,err=pcall(function() assert(loadfile(base..'scripts/viewer-decode-health.lua'))();events['start-file']();events['file-loaded']() end)
if not ok then finish(false,err);return end
local phase=1
real.add_periodic_timer(.1,function()
    if phase==1 and latest and latest.status=='complete' then
        local last=latest.runs[#latest.runs]
        if latest.errors~=8001 or not last or last[3]~=1 then finish(false,'Evidence tail missing');return end
        events['start-file']()
        local source=assert(io.open(file,'ab'));source:write('changed');source:close()
        phase=2;events['file-loaded']()
    elseif phase==2 and latest and latest.status=='unavailable' then
        phase=3;finish(latest.reason=='no decodable frames','Zero-frame state incorrect')
    end
end)
real.add_timeout(6,function() if phase~=3 then finish(false,'Health reader timeout') end end)
