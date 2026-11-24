-- One native adapter service per player. Replaces the decoder input only;
-- mpv path/playlist identity continue to refer to the user's original file.
local utils=require 'mp.utils'
local source=assert(loadfile(mp.find_config_file('script-modules/viewer-media-source.lua')))()
local discover=assert(loadfile(mp.find_config_file('script-modules/viewer-source-playlist.lua')))()
source.register_extensions()
local helper=mp.find_config_file('windows/media-source.exe')
local paths=assert(loadfile(mp.find_config_file('script-modules/viewer-paths.lua')))()
local ready=paths.file('mpv-media-source-'..mp.get_property_number('pid')..'.json')
local process,timer,service=nil,nil,nil
local waiting={}
local generation=0
local function deliver(err)
    local callbacks=waiting;waiting={}
    for _,callback in ipairs(callbacks) do callback(err) end
end
local function start(callback)
    if service then callback();return end
    waiting[#waiting+1]=callback
    if process then return end
    if not helper then deliver('Media source executable is missing');return end
    os.remove(ready);os.remove(ready..'.pending')
    local deadline=mp.get_time()+6
    process=mp.command_native_async({name='subprocess',args={helper,'--serve',tostring(mp.get_property_number('pid')),ready},
        playback_only=false,capture_stdout=true,capture_stderr=true},function(ok,result)
        process=nil;service=nil
        mp.set_property_native('user-data/viewer/media-source-service',{})
        if timer then timer:kill();timer=nil end
        os.remove(ready);os.remove(ready..'.pending')
        if #waiting>0 then deliver(result and result.stderr or 'Media source stopped') end
    end)
    timer=mp.add_periodic_timer(.01,function()
        local f=io.open(ready,'rb');local data=f and f:read(4096);if f then f:close() end
        local parsed=data and utils.parse_json(data)
        if parsed and parsed.base then
            service=parsed;mp.set_property_native('user-data/viewer/media-source-service',service)
            timer:kill();timer=nil;os.remove(ready);deliver()
        elseif mp.get_time()>deadline then
            timer:kill();timer=nil;deliver('Media source startup timed out')
            if process then mp.abort_async_command(process) end
        end
    end)
end
mp.register_script_message('resolve',function(script,id,path)
    start(function(err)
        mp.commandv('script-message-to',script,'media-source-result',id,not err and source.byte_input(path) or '',err or '')
    end)
end)
mp.add_hook('on_load',9,function(hook)
    generation=generation+1;local token=generation
    if mp.get_property_native('user-data/viewer/image-stream',{}).active then return end
    local path=source.path(mp.get_property('path',''))
    if not source.adapted(path) then return end
    discover(source,path)
    hook:defer()
    start(function(err)
        if token==generation then
            if err then mp.msg.error(err);mp.osd_message('无法加载媒体：'..err,5)
            else mp.set_property('stream-open-filename',source.input(path)) end
        end
        hook:cont()
    end)
end)
mp.register_event('shutdown',function()
    if timer then timer:kill() end
    if process then mp.abort_async_command(process) end
    os.remove(ready);os.remove(ready..'.pending')
end)
