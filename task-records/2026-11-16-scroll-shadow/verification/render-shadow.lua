local a=require('mp.assdraw').ass_new()
local style=assert(loadfile(mp.find_config_file('script-modules/viewer-style.lua')))()
local dims=mp.get_property_native('osd-dimensions')
local function rect(x,y,w,h,c)
 a:new_event();a:pos(0,0);a:an(7);a:append('{\\bord0\\shad0\\1c&H'..c..'&}');a:draw_start();a:rect_cw(x,y,x+w,y+h);a:draw_stop()
end
rect(0,0,dims.w,dims.h,'FFFFFF')
rect(0,300,1000,260,'303030')
for _,y in ipairs({60,340}) do style.scroll(a,{x=60,y=y,w=800,h=160},50,100,2) end
style.scroll(a,{x=920,y=60,w=32,h=160},50,100,2)
local ov=mp.create_osd_overlay('ass-events');ov.z=10000;ov.res_x=dims.w;ov.res_y=dims.h;ov.data=a.text;ov:update()
mp.register_script_message('remove',function() ov:remove() end)
