-- Mode detection runs once per file, so zoom/metadata changes cannot reset the view.
local media=assert(loadfile(mp.find_config_file('script-modules/viewer-media.lua')))()
local saved_loop
local current_mode,loaded
local audio_loops
local function apply(force)
    if not loaded then return end
    local tracks=mp.get_property_native('track-list') or {}
    -- Ignore the empty decoder-teardown state between two files.
    if not force and #tracks==0 then return end
    local mode=media.mode(tracks)
    if not force and mode==current_mode then return end
    if current_mode=='audio' and mode~='audio' and audio_loops then
        mp.set_property('loop-file',audio_loops.file);mp.set_property('loop-playlist',audio_loops.playlist);audio_loops=nil
    end
    current_mode=mode
    local image = mode=='image'
    if image then
        if saved_loop == nil then saved_loop = mp.get_property("loop-file", "no") end
        mp.set_property("loop-file", "inf")
        mp.commandv("enable-section", "image-viewer")
    else
        if saved_loop ~= nil then mp.set_property("loop-file", saved_loop); saved_loop = nil end
        mp.commandv("disable-section", "image-viewer")
    end
    if mode=='audio' and not audio_loops then audio_loops={file=mp.get_property('loop-file','no'),playlist=mp.get_property('loop-playlist','no')} end
    mp.set_property_native("user-data/viewer/is-image", image)
    mp.set_property('user-data/viewer/mode',mode)
    mp.commandv("script-message-to", "viewer_ui", "file-mode", mode)
    mp.commandv("script-message-to", "viewer_audio", "file-mode", mode)
    mp.commandv("script-message-to", "modernz", "osc-visibility", mode=='video' and "auto" or "never", "yes")
end
mp.register_event('file-loaded',function() loaded=true;apply(true) end)
mp.register_event('start-file',function() loaded=false end)
mp.register_event('end-file',function() loaded=false end)
mp.observe_property('track-list','native',function() apply(false) end)
