-- Source previews must not register or maintain Windows associations.
if os.getenv('UMV_DEV_MODE')=='1' then return end
-- Start association maintenance off the playback path for both portable and installed builds.
local guard=mp.find_config_file('windows/media-association-guard.exe')
if not guard then return end
local marker=mp.find_config_file('windows/installation-mode.flag')
if marker then
    local file=io.open(marker,'rb')
    local mode=file and file:read('*l')
    if file then file:close() end
    if mode~='enabled' then return end
end
do
    mp.command_native_async({name='subprocess',args={guard,'--bootstrap'},detach=true,playback_only=false,
        capture_stdout=false,capture_stderr=false},function(ok,result)
        if not ok or not result or result.status~=0 then mp.msg.warn('Association maintenance bootstrap failed') end
    end)
end
