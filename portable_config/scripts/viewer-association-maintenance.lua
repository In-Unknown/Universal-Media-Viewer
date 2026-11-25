-- Start association maintenance off the playback path for both portable and installed builds.
local utils=require 'mp.utils'
local installer=mp.find_config_file('windows/install-association-guard.ps1')
if not installer then return end
local marker=mp.find_config_file('windows/installation-mode.flag')
if marker then
    local file=io.open(marker,'rb')
    local mode=file and file:read('*l')
    if file then file:close() end
    if mode~='enabled' then return end
end
mp.add_timeout(1,function()
    local shell=utils.join_path(os.getenv('SystemRoot') or 'C:\\Windows','System32/WindowsPowerShell/v1.0/powershell.exe')
    mp.command_native_async({name='subprocess',args={shell,'-NoLogo','-NoProfile','-NonInteractive',
        '-ExecutionPolicy','Bypass','-File',installer,'-Bootstrap'},playback_only=false,
        capture_stdout=false,capture_stderr=false},function(ok,result)
        if not ok or not result or result.status~=0 then mp.msg.warn('Association maintenance bootstrap failed') end
    end)
end)
