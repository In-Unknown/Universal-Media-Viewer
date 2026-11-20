-- One playback policy for audio/video. Images keep directory order.
local modes={'list','shuffle','single','stop'}
local names={list='列表循环',shuffle='随机列表',single='单循环',stop='播完即停'}
local current,shuffled='shuffle',false
local function publish()
    mp.set_property('user-data/viewer/playback-mode',current)
    mp.set_property('user-data/viewer/playback-name',names[current])
end
local function apply()
    if mp.get_property_native('user-data/viewer/mode')=='image' then return end
    if current~='shuffle' and shuffled then mp.commandv('playlist-unshuffle');shuffled=false end
    mp.set_property('loop-file',current=='single' and 'inf' or 'no')
    mp.set_property('loop-playlist',(current=='list' or current=='shuffle') and 'inf' or 'no')
    mp.set_property('keep-open',current=='stop' and 'always' or 'yes')
    if current=='shuffle' and not shuffled and mp.get_property_number('playlist-count',0)>1 then
        mp.commandv('playlist-shuffle');shuffled=true
    end
    publish()
end
mp.register_script_message('cycle',function()
    for i,v in ipairs(modes) do if current==v then current=modes[i%#modes+1];break end end
    apply();mp.commandv('script-message-to','viewer_feedback','toast',names[current])
end)
mp.register_script_message('adjacent',function(delta)
    delta=tonumber(delta) or 1
    local pos,count=mp.get_property_number('playlist-pos',0),mp.get_property_number('playlist-count',0)
    if pos+delta<0 or pos+delta>=count then
        local kind=mp.get_property_native('user-data/viewer/mode','video')
        local suffix=kind=='audio' and '首' or kind=='image' and '张' or '个视频'
        mp.commandv('script-message-to','viewer_feedback','toast',(delta>0 and '已是最后一' or '已是第一')..suffix)
        return
    end
    mp.commandv('playlist-'..(delta>0 and 'next' or 'prev'),'weak')
end)
mp.observe_property('user-data/viewer/mode','native',function(_,mode)
    if mode=='image' then
        if shuffled then mp.commandv('playlist-unshuffle');shuffled=false end
        mp.set_property('loop-file','no')
        mp.set_property('loop-playlist','no')
        mp.set_property('keep-open',mp.get_property_native('user-data/viewer/image-stream',{}).active and 'always' or 'yes')
    elseif mode=='audio' or mode=='video' then apply() end
end)
mp.register_event('file-loaded',function() mp.add_timeout(0,apply) end)
publish()
