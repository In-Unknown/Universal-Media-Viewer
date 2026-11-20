-- Refresh Windows' composed folder covers after a real local video loads.
-- One bounded helper at a time; no Explorer watcher or startup registration.
local utils=require 'mp.utils'
local media=assert(loadfile(mp.find_config_file('script-modules/viewer-media.lua')))()
local worker=mp.find_config_file('windows/cover-worker.exe')
local active,pending,closing=nil,{},false
local function run_next()
    if active or closing or #pending==0 or not worker then return end
    local path=table.remove(pending,1)
    active=mp.command_native_async({name='subprocess',playback_only=false,capture_stdout=true,
        args={worker,'--refresh-video-folders',path}},function(ok,result)
        active=nil;if closing then return end
        local status=result and utils.parse_json(result.stdout or '') or {}
        status=status or {};status.ok=ok and result and result.status==0 or false
        -- Counts only: do not persist a history of the user's folder paths.
        mp.set_property_native('user-data/viewer/folder-preview',status)
        run_next()
    end)
end
mp.register_event('file-loaded',function()
    if media.mode()~='video' then return end
    local moving=false
    for _,t in ipairs(mp.get_property_native('track-list',{})) do
        if t.type=='video' and not t.external and not t.albumart and not t.image then moving=true;break end
    end
    if not moving then return end
    local path=mp.get_property('path','')
    if path:match('^%a[%w+.-]*://') or not utils.file_info(path) then return end
    if not path:match('^%a:[/\\]') and not path:match('^[/\\][/\\]') then
        path=utils.join_path(mp.get_property('working-directory',''),path)
    end
    local folder=utils.split_path(path)
    -- Rapid switches in one folder need only the newest pending request.
    for i=#pending,1,-1 do if utils.split_path(pending[i])==folder then table.remove(pending,i) end end
    if #pending>=16 then table.remove(pending,1) end
    pending[#pending+1]=path;run_next()
end)
mp.register_event('shutdown',function()
    closing=true;pending={};if active then mp.abort_async_command(active);active=nil end
end)
