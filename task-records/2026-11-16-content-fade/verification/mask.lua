local ass=require 'mp.assdraw'
local style=assert(loadfile(mp.find_config_file('script-modules/viewer-style.lua')))()
local a=ass.ass_new();local d=mp.get_property_native('osd-dimensions')
local function rect(x,y,w,h,c,alpha)
 a:new_event();a:pos(0,0);a:an(7);a:append(string.format('{\\bord0\\shad0\\1c&H%s&\\1a&H%02X&}',c,alpha or 0));a:draw_start();a:rect_cw(x,y,x+w,y+h);a:draw_stop()
end
rect(0,0,d.w,d.h,'303030')
local start=#a.text
rect(100,100,40,240,'FFFFFF')
rect(160,100,40,240,'FFFFFF',128)
for y=100,320,25 do
 a:new_event();a:pos(230,y);a:an(7);a:append('{\\fnSegoe UI\\fs24\\bord0\\shad0\\1c&HFFFFFF&\\clip(80,100,800,340)}逐渐透明 Fade content')
end
style.fade_content(a,start,{x=80,y=100,w=720,h=240},true,true,70)
local ov=mp.create_osd_overlay('ass-events');ov.z=10000;ov.res_x=d.w;ov.res_y=d.h;ov.data=a.text;ov:update()
mp.register_script_message('remove',function() ov:remove() end)
