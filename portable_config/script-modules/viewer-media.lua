-- Shared mode policy. Keep image detection and image-list counting together.
local M={extensions={}}
for ext in ('apng avif bmp dib dpx exr gif hdr heic heif ico j2k j2c jpc jp2 jpx jpe jpeg jpg jfif jif jfi jxl pam pbm pcx pfm pgm png pnm ppm qoi svg tga tif tiff webp xbm xpm'):gmatch('%S+') do M.extensions[ext]=true end
function M.image_path(path)
    local ext=tostring(path or ''):gsub('[?#].*$',''):match('%.([^./\\]+)$')
    return ext and M.extensions[ext:lower()] or false
end
-- Decoded tracks are authoritative. Album art is not moving video and an
-- extension cannot turn a real movie into a photo (or a song into a movie).
function M.mode(tracks)
    local audio,image,video=false,false,false
    for _,t in ipairs(tracks or mp.get_property_native('track-list') or {}) do
        if not t.external then
            if t.type=='audio' then audio=true
            elseif t.type=='video' and not t.albumart then
                if t.image then image=true else video=true end
            end
        end
    end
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
function M.image_position()
    local total,current=0,0
    local pos=mp.get_property_number('playlist-pos',-1)
    for i,item in ipairs(mp.get_property_native('playlist') or {}) do
        if M.image_path(item.filename) or (i-1==pos and M.current_image()) then
            total=total+1;if i-1==pos then current=total end
        end
    end
    return current,total
end
return M
