-- Shared mode policy. Keep image detection and image-list counting together.
local M={extensions={}}
local source=assert(loadfile(mp.find_config_file('script-modules/viewer-media-source.lua')))()
for _,ext in ipairs(mp.get_property_native('options/image-exts') or {}) do M.extensions[ext]=true end
function M.image_path(path)
    return source.kind(path)=='image'
end
function M.animation()
    local t=mp.get_property_native('current-tracks/video') or {}
    return t.codec=='gif' and mp.get_property('file-format')=='gif'
end
-- Decoded tracks are authoritative. Album art is not moving video and an
-- extension cannot turn a real movie into a photo (or a song into a movie).
function M.mode(tracks)
    if mp.get_property_native('user-data/viewer/image-stream',{}).active then return 'image' end
    local audio,image,video=false,false,false
    for _,t in ipairs(tracks or mp.get_property_native('track-list') or {}) do
        if not t.external then
            if t.type=='audio' then audio=true
            elseif t.type=='video' and not t.albumart then
                if t.image then image=true else video=true end
            end
        end
    end
    if video and not audio and M.animation() then return 'image' end
    if video then return 'video' end
    if audio then return 'audio' end
    if image then return 'image' end
    return 'video'
end
function M.current_image() return M.mode()=='image' end
function M.reveal(path)
    local utils=require 'mp.utils'
    if not path or not utils.file_info(path) then return end
    mp.command_native_async({name='subprocess',playback_only=false,
        args={'explorer.exe','/select,',(path:gsub('/','\\'))}},function(success,result)
        if not success or (result and result.status~=0) then mp.msg.warn('Could not reveal file in Explorer') end
    end)
end
local image_kinds={}
mp.register_event('file-loaded',function()
    local path=mp.get_property('path');if path then image_kinds[path]=nil end
end)
function M.image_position()
    local total,current=0,0
    local retained={}
    local pos=mp.get_property_number('playlist-pos',-1)
    for i,item in ipairs(mp.get_property_native('playlist') or {}) do
        local cached=image_kinds[item.filename]
        if cached==nil then cached=not not M.image_path(item.filename);image_kinds[item.filename]=cached end
        retained[item.filename]=cached
        if cached or (i-1==pos and M.current_image()) then
            total=total+1;if i-1==pos then current=total end
        end
    end
    image_kinds=retained
    return current,total
end
return M
