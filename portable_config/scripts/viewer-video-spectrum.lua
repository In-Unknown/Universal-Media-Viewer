local viewer_scene=assert(loadfile(mp.find_config_file('script-modules/viewer-scene.lua')))()
-- The same bounded spectrum tile pipeline as audio, fixed below video metadata.
local function module(n) return assert(loadfile(mp.find_config_file('script-modules/'..n..'.lua')))() end
local spectrum,art=module('viewer-audio-spectrum'),module('viewer-audio-art')
local spectrum_layout=module('viewer-spectrum-layout')
local assdraw=require 'mp.assdraw'
local header=mp.create_osd_overlay('ass-events');header.z=2100
local bounds,active=nil,false
local function enabled()
    active=mp.get_property_native('user-data/viewer/mode')=='video' and mp.get_property_native('user-data/viewer/info-visible',false)
    if not active then spectrum.stop();art.hide(45);header:remove() end
end
for _,p in ipairs({'user-data/viewer/mode','user-data/viewer/info-visible'}) do mp.observe_property(p,'native',enabled) end
mp.observe_property('user-data/viewer/video-spectrum','native',function(_,b) bounds=b end)
mp.register_script_message('wheel',function(n) if active then spectrum.zoom(tonumber(n)>0 and -1 or 1,art.release_image) end end)
mp.add_periodic_timer(1/30,function()
    if not active or not bounds or bounds.w<=0 or bounds.h<=0 or mp.get_property_native('window-minimized',false) then return end
    local path=mp.get_property('path')
    -- Mode/layout observers can lag the empty path between playlist entries.
    if not path or path=='' then spectrum.stop();art.hide(45);header:remove();return end
    spectrum.set({path=path,duration=mp.get_property_number('duration',0)},art.release_image)
    local pos=mp.get_property_number('time-pos',0)
    spectrum.ensure(pos,nil,art.release_image,bounds)
    local menu=mp.get_property_native('user-data/viewer/context-menu-open',false) and mp.get_property_native('user-data/viewer/context-menu-layout')
    art.begin_frame(menu and {menu} or {})
    art.spectrum(spectrum.visible(pos),pos,bounds,spectrum.revision,spectrum.span,spectrum.rate);art.end_frame()
    local a=assdraw.ass_new();spectrum_layout.header(a,bounds,spectrum.span,'EEEEEE')
    if header.data~=a.text or header.res_x~=bounds.dw or header.res_y~=bounds.dh then
        header.data=a.text;header.res_x=bounds.dw;header.res_y=bounds.dh;header:update()
    end
    mp.set_property_native('user-data/viewer/video-spectrum-status',spectrum.status(pos))
end)

viewer_scene.on_target(function() header.data='' end)
