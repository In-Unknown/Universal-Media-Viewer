-- Audio playback policy. Native playlist order handles both EOF and buttons.
local M={shuffled=false}
local names={sequence='顺序播放',list='列表循环',single='单曲循环',shuffle='随机播放'}
function M.state()
    if M.shuffled then return 'shuffle' end
    if mp.get_property('loop-file')=='inf' then return 'single' end
    return mp.get_property('loop-playlist')=='inf' and 'list' or 'sequence'
end
function M.cycle()
    local current=M.state()
    local nextmode=({sequence='list',list='single',single='shuffle',shuffle='sequence'})[current]
    if M.shuffled then mp.commandv('playlist-unshuffle');M.shuffled=false end
    mp.set_property('loop-file',nextmode=='single' and 'inf' or 'no')
    mp.set_property('loop-playlist',nextmode~='sequence' and 'inf' or 'no')
    if nextmode=='shuffle' then mp.commandv('playlist-shuffle');M.shuffled=true end
    return names[nextmode]
end
function M.leave()
    if M.shuffled then mp.commandv('playlist-unshuffle');M.shuffled=false end
end
return M
