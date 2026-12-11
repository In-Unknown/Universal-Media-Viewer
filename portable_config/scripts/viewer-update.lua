-- Development windows render update controls without touching an installation.
if os.getenv('UMV_DEV_MODE')=='1' then
    mp.set_property_native('user-data/viewer/development',true)
    local function preview()
        mp.set_property_native('user-data/viewer/update',{
            status=os.getenv('UMV_DEV_UPDATE_PREVIEW')=='1' and 'available' or 'development',
            current_version='开发版',latest_version='开发预览',package_kind='development',download_url='',development=true})
    end
    mp.register_script_message('check',function()
        preview()
        mp.commandv('script-message-to','viewer_feedback','toast','开发预览：不检查发行版本')
    end)
    mp.register_script_message('install',function()
        mp.set_property_native('user-data/viewer/dev-update-clicked',true)
        mp.commandv('script-message-to','viewer_feedback','toast','开发预览：更新按钮已触发')
    end)
    mp.add_timeout(.2,preview)
    return
end

-- Query the independent updater asynchronously; it never runs on the playback thread.
local utils=require 'mp.utils'
local config=mp.find_config_file('mpv.conf')
if not config then return end
local configdir=utils.split_path(config)
local root=utils.join_path(configdir,'..')
local updater=utils.join_path(root,'umv-updater.exe')
if not utils.file_info(updater) then return end
local checking,launching=false,false
local function publish(result)
    mp.set_property_native('user-data/viewer/update',result)
end
local function toast(message)
    mp.commandv('script-message-to','viewer_feedback','toast',message)
end
local function check(manual)
    if checking or launching then return end
    checking=true
    mp.command_native_async({name='subprocess',args={updater,manual and '--check-fresh' or '--check',root},playback_only=false,
        capture_stdout=true,capture_stderr=true},function(ok,r)
        checking=false
        local result=r and utils.parse_json(r.stdout or '')
        if not result then result={status='error',message='无法检查更新，请稍后重试'} end
        publish(result)
        if manual then
            toast(result.status=='available' and ('发现新版 '..result.latest_version..'，点击更新按钮安装') or
                result.status=='current' and ('当前没有可用更新（本机 '..result.current_version..'，最新正式版 '..result.latest_version..'）') or
                ('检查更新失败：'..(result.message or '网络连接失败')))
        end
    end)
end
local function install()
    if launching then return end
    local result=mp.get_property_native('user-data/viewer/update',{})
    if result.status~='available' then check(true);return end
    launching=true
    mp.command_native_async({name='subprocess',args={updater,'--update',root},playback_only=false,
        capture_stdout=false,capture_stderr=false},function(ok,r)
        launching=false
        if not ok or not r or r.status~=0 then toast('未能启动更新，请重试') end
    end)
end
mp.register_script_message('check',function() check(true) end)
mp.register_script_message('install',install)
mp.add_timeout(2,function() check(false) end)
