-- One asynchronous dependency installer per player; cross-player locking is
-- owned by PowerShell. Download only when the local pinned tools are missing.
local utils=require 'mp.utils'
local tools=assert(loadfile(mp.find_config_file('script-modules/viewer-tools.lua')))()
local paths=assert(loadfile(mp.find_config_file('script-modules/viewer-paths.lua')))()
local installer=mp.find_config_file('windows/ensure-media-tools.ps1')
local status=paths.file('media-tools-'..mp.get_property_number('pid')..'.json')
local process,timer,attempted
local waiting={}
local function publish(value) mp.set_property_native('user-data/viewer/dependencies',value) end
local function finish(ok,message)
    if timer then timer:kill();timer=nil end
    process=nil
    os.remove(status);os.remove(status..'.pending')
    publish({state=ok and 'ready' or 'error',message=message or ''})
    if not ok then
        mp.msg.error('Media tools: '..tostring(message))
        mp.osd_message('媒体分析组件下载失败，基础播放仍可用。联网后重新打开重试。',8)
    else mp.osd_message('媒体分析组件已就绪',2) end
    local callbacks=waiting;waiting={}
    for _,callback in ipairs(callbacks) do callback() end
end
local function ensure(callback)
    if tools.available() then publish({state='ready'});if callback then callback() end;return end
    if attempted and not process then if callback then callback() end;return end
    if callback then waiting[#waiting+1]=callback end
    if process then return end
    attempted=true;publish({state='starting'})
    mp.osd_message('首次使用：正在下载媒体分析组件，请稍候…',10)
    local shell=utils.join_path(os.getenv('SystemRoot') or 'C:\\Windows','System32/WindowsPowerShell/v1.0/powershell.exe')
    if not installer then finish(false,'Installer is missing');return end
    os.remove(status);os.remove(status..'.pending')
    process=mp.command_native_async({name='subprocess',args={shell,'-NoLogo','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',installer,'-StatusPath',status},
        playback_only=false,capture_stdout=true,capture_stderr=true},function(ok,result)
        -- Windows PowerShell stderr may be OEM/GBK, not UTF-8. Do not put raw
        -- stderr into mpv JSON properties; installer status is explicitly UTF-8.
        local f=io.open(status,'rb');local data=f and f:read('*a');if f then f:close() end
        local state=data and utils.parse_json(data)
        finish(ok and result and result.status==0 and tools.available(),state and state.message or ('Installer exit code: '..tostring(result and result.status or 'unknown')))
    end)
    timer=mp.add_periodic_timer(.5,function()
        local f=io.open(status,'rb');local data=f and f:read('*a');if f then f:close() end
        local state=data and utils.parse_json(data)
        if state then
            publish(state)
            local message=state.state=='downloading' and string.format('正在下载媒体分析组件：%.0f%%',100*(state.bytes or 0)/math.max(1,state.total or 1))
                or state.state=='waiting' and '正在等待其他播放器安装媒体分析组件…'
                or state.state=='verifying' and '正在校验媒体分析组件…'
                or state.state=='installing' and '正在安装媒体分析组件…'
            if message then mp.osd_message(message,2) end
        end
    end)
end
mp.add_hook('on_load',1,function(hook)
    if tools.available() or attempted and not process then return end
    hook:defer();ensure(function() hook:cont() end)
end)
mp.add_timeout(0,function() ensure() end)
mp.register_event('shutdown',function()
    if timer then timer:kill() end
    if process then mp.abort_async_command(process) end
    os.remove(status);os.remove(status..'.pending')
end)
