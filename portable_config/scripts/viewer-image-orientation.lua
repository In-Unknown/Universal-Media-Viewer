-- Normalize saved JPEG EXIF rotation in decoded frames. A frame's orientation must
-- travel with its pixels, rather than changing the previous VO frame's camera.
local metadata=assert(loadfile(mp.find_config_file('script-modules/viewer-metadata.lua')))()
local active=false
local function remove(label)
    for _,filter in ipairs(mp.get_property_native('vf',{})) do
        if filter.label==label then mp.commandv('vf','remove','@'..label);return end
    end
end
local function user_rotation()
    if active then
        mp.commandv('vf','add','@viewer-image-orientation-tag:format=rotate='..mp.get_property_number('video-rotate',0))
    end
end
mp.add_hook('on_preloaded',55,function()
    active=false
    remove('viewer-image-orientation');remove('viewer-image-orientation-tag')
    mp.set_property_native('user-data/viewer/image-orientation',{})
    if mp.get_property_native('user-data/viewer/image-stream',{}).active
        or mp.get_property('video-rotate')=='no' then return end
    local image=false
    for _,track in ipairs(mp.get_property_native('track-list',{})) do
        if track.type=='video' and track.image and not track.albumart and not track.external then image=true;break end
    end
    if not image then return end
    local rotate=metadata.read(mp.get_property('path','')).rotate
    local filter=({[90]='transpose=clock',[180]='hflip,vflip',[270]='transpose=cclock'})[rotate]
    if not filter then return end
    mp.commandv('vf','add','@viewer-image-orientation:lavfi=['..filter..']')
    active=true;user_rotation()
    mp.set_property_native('user-data/viewer/image-orientation',{rotate=rotate})
end)
mp.observe_property('video-rotate','native',user_rotation)
