-- Keep decoded images within the D3D11 16384-pixel texture limit. The source
-- stays unchanged; only oversized images receive this pre-upload CPU filter.
local media=assert(loadfile(mp.find_config_file('script-modules/viewer-media.lua')))()
local metadata=assert(loadfile(mp.find_config_file('script-modules/viewer-metadata.lua')))()
mp.add_hook('on_preloaded',50,function()
    for _,filter in ipairs(mp.get_property_native('vf') or {}) do
        if filter.label=='viewer-large-image' then mp.commandv('vf','remove','@viewer-large-image');break end
    end
    mp.set_property_native('user-data/viewer/large-image',{})
    if mp.get_property_native('user-data/viewer/image-stream',{}).active then return end
    if not media.current_image() then return end
    local track=mp.get_property_native('current-tracks/video') or {}
    local h=metadata.read(mp.get_property('path',''))
    local w,height=h.width or track['demux-w'],h.height or track['demux-h']
    if w and height and math.max(w,height)>16000 then
        -- Leave room for alignment and screenshot render targets; SAR rounding
        -- at exactly 16384 can otherwise request an oversized intermediate FBO.
        mp.commandv('vf','add','@viewer-large-image:lavfi=[scale=w=16000:h=16000:force_original_aspect_ratio=decrease:flags=lanczos,setsar=1]')
        mp.set_property_native('user-data/viewer/large-image',{width=w,height=height,limit=16000})
    end
end)
