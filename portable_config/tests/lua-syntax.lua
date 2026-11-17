local utils=require 'mp.utils'
local failures=0
for _,folder in ipairs({'scripts','script-modules'}) do
    local dir=utils.join_path(mp.get_property('working-directory'),'portable_config/'..folder)
    for _,file in ipairs(utils.readdir(dir,'files') or {}) do
        if file:match('%.lua$') then
            local fn,err=loadfile(utils.join_path(dir,file))
            if not fn then failures=failures+1;mp.msg.error(err) end
        end
    end
end
mp.msg.info('Lua syntax failures: '..failures)
mp.commandv('quit',failures)
