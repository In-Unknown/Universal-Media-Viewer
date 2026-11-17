-- Resolve project-local tools even before installation. The startup owner
-- downloads missing dependencies; feature modules must not fail at import time.
local utils=require 'mp.utils'
local M={}
local directory=assert(mp.find_config_file('windows'))
local f=assert(io.open(utils.join_path(directory,'media-tools.json'),'rb'))
local manifest=assert(utils.parse_json(f:read('*a')));f:close()
for _,entry in ipairs(manifest.files) do
    M[entry.name:gsub('%.exe$','')]=utils.join_path(directory,'ffmpeg/bin/'..entry.name)
end
function M.available()
    for _,entry in ipairs(manifest.files) do
        local stat=utils.file_info(utils.join_path(directory,'ffmpeg/bin/'..entry.name))
        if not stat or not stat.is_file or stat.size~=entry.bytes then return false end
    end
    return true
end
return M
