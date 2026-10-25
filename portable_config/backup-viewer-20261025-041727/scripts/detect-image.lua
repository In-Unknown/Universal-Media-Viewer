local opts = {
    command_on_first_image_loaded = "",
    command_on_image_loaded = "",
    command_on_non_image_loaded = "",
}
local options = require "mp.options"
local msg = require "mp.msg"

options.read_options(opts, nil, function() end)

local function run_maybe(command)
    if command ~= "" then
        mp.command(command)
    end
end

local was_image = false

local image_extensions = {
    avif = true,
    bmp = true,
    gif = true,
    heic = true,
    heif = true,
    j2k = true,
    jp2 = true,
    jpeg = true,
    jpg = true,
    jxl = true,
    png = true,
    qoi = true,
    svg = true,
    tga = true,
    tif = true,
    tiff = true,
    webp = true,
}

local function set_image(is_image)
    if is_image and not was_image then
        msg.info("First image detected")
        run_maybe(opts.command_on_first_image_loaded)
    end
    if is_image then
        msg.info("Image detected")
        run_maybe(opts.command_on_image_loaded)
    end
    if not is_image and was_image then
        msg.info("Non-image detected")
        run_maybe(opts.command_on_non_image_loaded)
    end
    was_image = is_image
end

local properties = {}

local function properties_changed()
    local dwidth = properties.dwidth
    local tracks = properties["track-list"]
    local path = properties.path
    local framecount = properties["estimated-frame-count"]

    if not path or path == "" then
        return
    end
    if not tracks or #tracks == 0 then
        return
    end

    local audio_tracks = 0
    for _, track in ipairs(tracks) do
        if track.type == "audio" then
            audio_tracks = audio_tracks + 1
        end
    end

    local extension = path:match("%.([^./\\]+)$")
    local extension_is_image = extension and image_extensions[extension:lower()]

    if extension_is_image and dwidth and dwidth > 0 then
        set_image(true)
    elseif not framecount and audio_tracks > 0 then
        set_image(false)
    elseif framecount and dwidth and dwidth > 0 then
        set_image((framecount == 0 or framecount == 1) and audio_tracks == 0)
    end
end

local function observe(property)
    mp.observe_property(property, "native", function(_, value)
        if value ~= properties[property] then
            properties[property] = value
            properties_changed()
        end
    end)
end

observe("estimated-frame-count")
observe("track-list")
observe("dwidth")
observe("path")
