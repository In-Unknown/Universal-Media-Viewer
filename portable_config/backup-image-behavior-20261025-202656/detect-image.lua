-- Mode detection runs once per file, so zoom/metadata changes cannot reset the view.
local image_extensions = {}
for ext in ("apng avif bmp dib dpx exr gif hdr heic heif ico j2k jp2 jpe jpeg jpg jxl pam pbm pcx pfm pgm png pnm ppm qoi svg tga tif tiff webp xbm xpm"):gmatch("%S+") do
    image_extensions[ext] = true
end
local saved_loop
mp.register_event("file-loaded", function()
    local path = mp.get_property("path", "")
    local ext = path:match("%.([^./\\]+)$")
    local image = ext and image_extensions[ext:lower()] or false
    local track = mp.get_property_native("current-tracks/video")
    image = image or (track and track.image and not track.albumart) or false
    if image then
        if saved_loop == nil then saved_loop = mp.get_property("loop-file", "no") end
        mp.set_property("loop-file", "inf")
        mp.commandv("enable-section", "image-viewer")
    else
        if saved_loop ~= nil then mp.set_property("loop-file", saved_loop); saved_loop = nil end
        mp.commandv("disable-section", "image-viewer")
    end
    mp.set_property_native("user-data/viewer/is-image", image)
    mp.commandv("script-message-to", "viewer_ui", "file-mode", image and "image" or "video")
    mp.commandv("script-message-to", "modernz", "osc-visibility", image and "never" or "auto", "yes")
end)
