-- The installer provisions these tools. Playback can start even after a
-- partial manual extraction or deletion of an optional analysis executable.
local tools=assert(loadfile(mp.find_config_file('script-modules/viewer-tools.lua')))()
local ready=tools.available()
mp.set_property_native('user-data/viewer/dependencies',{
    state=ready and 'ready' or 'missing',
    message=ready and '' or '媒体分析组件缺失，请重新运行安装向导或完整解压便携包。',
})
