-- Client of the single policy owner in viewer-playback.lua.
local M={}
function M.state() return mp.get_property_native('user-data/viewer/playback-mode','shuffle') end
function M.name() return mp.get_property_native('user-data/viewer/playback-name','随机列表') end
function M.cycle() mp.commandv('script-message-to','viewer_playback','cycle') end
function M.leave() end
return M
