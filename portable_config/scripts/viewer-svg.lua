-- This mpv build has an SVG demuxer but no SVG decoder. Keep the source path
-- and playlist identity, replacing only the byte stream opened by the decoder.
local utils=require 'mp.utils'
local paths=assert(loadfile(mp.find_config_file('script-modules/viewer-paths.lua')))()
local content=assert(loadfile(mp.find_config_file('script-modules/viewer-content.lua')))()
local renderer=mp.find_config_file('windows/resvg-0.50/resvg.exe')
local temporary
local function cleanup() if temporary then os.remove(temporary);temporary=nil end end
mp.add_hook('on_load',10,function(hook)
    cleanup()
    local path=mp.get_property('path','')
    local stream=mp.get_property_native('user-data/viewer/image-stream',{})
    if stream.active or stream.failed then return end
    local detected=content.read(path);if detected and detected.format~='svg' then return end
    if not renderer or not path:lower():match('%.svg$') or path:match('^%a[%w+.-]*://') then return end
    if not utils.file_info(path) then return end
    temporary=paths.file(string.format('mpv-svg-%d-%d.png',mp.get_property_number('pid'),mp.get_time()*1000000))
    local output=temporary
    hook:defer()
    local request,timeout,finished
    local function done(ok,result)
        if finished then return end;finished=true
        if timeout then timeout:kill() end
        if ok and result and result.status==0 and utils.file_info(output) then
            mp.set_property('stream-open-filename',output)
        else
            mp.msg.error('SVG rendering failed: '..tostring(result and result.stderr or 'timeout'))
            cleanup()
        end
        hook:cont()
    end
    request=mp.command_native_async({name='subprocess',playback_only=false,capture_stderr=true,
        args={renderer,'--width','4096','--height','4096',path,output}},done)
    timeout=mp.add_timeout(10,function() mp.abort_async_command(request);done(false) end)
end)
mp.register_event('end-file',cleanup)
mp.register_event('shutdown',cleanup)
