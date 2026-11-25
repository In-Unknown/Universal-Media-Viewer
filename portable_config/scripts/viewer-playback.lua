-- One playback policy for audio/video. Images keep directory order.
local modes={'list','shuffle','single','stop'}
local names={list='列表循环',shuffle='随机列表',single='单循环',stop='播完即停'}
local current,shuffled,chosen='list',false,false
local function publish()
    mp.set_property('user-data/viewer/playback-mode',current)
    mp.set_property('user-data/viewer/playback-name',names[current])
end
local function apply()
    if mp.get_property_native('user-data/viewer/playlist-rebuilding',false) then return end
    local mode=mp.get_property_native('user-data/viewer/mode')
    if mode~='audio' and mode~='video' then return end
    if current~='shuffle' and shuffled then mp.commandv('playlist-unshuffle');shuffled=false end
    -- A one-entry playlist loop is a seek in the existing decoder. Playlist
    -- looping would close/reopen the same file and rerun every load/UI hook.
    local one=mp.get_property_number('playlist-count',0)==1
    local looping=current=='list' or current=='shuffle'
    mp.set_property('loop-file',(current=='single' or looping and one) and 'inf' or 'no')
    mp.set_property('loop-playlist',looping and 'inf' or 'no')
    mp.set_property('keep-open',current=='stop' and 'always' or 'yes')
    if current=='shuffle' and not shuffled and mp.get_property_number('playlist-count',0)>1 then
        mp.commandv('playlist-shuffle');shuffled=true
    end
    publish()
end
mp.register_script_message('cycle',function()
    chosen=true
    for i,v in ipairs(modes) do if current==v then current=modes[i%#modes+1];break end end
    apply();mp.commandv('script-message-to','viewer_feedback','toast',names[current])
end)
mp.register_script_message('shuffle',function(toggle)
    chosen=true;current=toggle=='toggle' and current=='shuffle' and 'list' or 'shuffle';apply()
end)
-- Do not restart a still-image decoder on every repeat before it presents.
-- Retain the latest requested destination, while allowing each in-flight image
-- to reach playback-restart and one display interval before advancing again.
local requested,browsing,advance_timer,loading_position
local function advance()
    if browsing or requested==nil then return end
    local pos=mp.get_property_number('playlist-pos',0)
    if requested==pos then requested=nil;return end
    browsing=true;loading_position=requested
    mp.set_property_number('playlist-pos',requested)
end
mp.register_script_message('adjacent',function(delta)
    delta=(tonumber(delta) or 1)>0 and 1 or -1
    local pos,count=mp.get_property_number('playlist-pos',0),mp.get_property_number('playlist-count',0)
    local target=(requested or pos)+delta
    if target<0 or target>=count then
        mp.commandv('script-message-to','viewer_feedback','toast',delta>0 and '已是最后一个' or '已是第一个');return
    end
    if mp.get_property_native('user-data/viewer/mode')~='image' then
        mp.commandv('playlist-'..(delta>0 and 'next' or 'prev'),'weak');return
    end
    requested=target;advance()
end)
mp.register_event('start-file',function()
    if browsing and mp.get_property_number('playlist-pos')~=loading_position then
        requested=nil;browsing=false
        if advance_timer then advance_timer:kill() end
    end
end)
mp.register_event('playback-restart',function()
    if not browsing then return end
    if advance_timer then advance_timer:kill() end
    advance_timer=mp.add_timeout(1/math.max(20,mp.get_property_number('display-fps',60)),function()
        browsing=false;advance()
    end)
end)
mp.register_event('end-file',function(e)
    if e.reason=='error' then browsing=false;advance() end
end)
mp.observe_property('user-data/viewer/mode','native',function(_,mode)
    if mode=='image' then
        if shuffled then mp.commandv('playlist-unshuffle');shuffled=false end
        mp.set_property('loop-file',mp.get_property('file-format')=='gif' and 'inf' or 'no')
        mp.set_property('loop-playlist','no')
        mp.set_property('keep-open',mp.get_property_native('user-data/viewer/image-stream',{}).active and 'always' or 'yes')
    elseif mode=='audio' or mode=='video' then
        -- Direct video launches follow the folder. Keep the established audio
        -- default; an explicit mode choice remains authoritative across files.
        if not chosen then current=mode=='audio' and 'shuffle' or 'list' end
        apply()
    end
end)
mp.register_event('file-loaded',function() mp.add_timeout(0,apply) end)
-- playlist-count is derived and does not notify reliably when a file is
-- appended. The playlist itself is the canonical change signal.
mp.observe_property('playlist','native',function() apply() end)
mp.observe_property('user-data/viewer/playlist-rebuilding','bool',function(_,busy)
    if busy==false then apply() end
end)
mp.observe_property('user-data/viewer/playlist-generation','number',function(_,value)
    if not value then return end
    -- The directory owner has installed a new canonical order and cleared the
    -- previous shuffle mapping without replacing the current playing entry.
    shuffled=false
    if current=='shuffle' and mp.get_property_native('user-data/viewer/mode')~='image'
        and mp.get_property_number('playlist-count',0)>1 then
        mp.commandv('playlist-shuffle');shuffled=true
    end
end)
publish()
