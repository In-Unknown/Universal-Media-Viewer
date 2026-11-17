-- Run without other scripts: export mpv's parsed configuration plus adapters.
local utils=require 'mp.utils'
local source=assert(loadfile(mp.find_config_file('script-modules/viewer-media-source.lua')))()
source.register_extensions()
local groups={}
for _,kind in ipairs({'image','video','audio'}) do groups[kind]=mp.get_property_native('options/'..kind..'-exts') end
print('VIEWER_FORMATS='..utils.format_json(groups))
mp.add_timeout(.1,function() mp.commandv('quit') end)
