-- Fast native text metrics. Calibrate each font size once against libass;
-- dynamic text and selection prefixes never require synchronous OSD renders.
local ffi=require 'ffi'
ffi.cdef[[
typedef struct { long cx,cy; } VIEW_TEXT_SIZE;
void * __stdcall CreateCompatibleDC(void *);
void * __stdcall CreateFontW(int,int,int,int,int,unsigned long,unsigned long,unsigned long,unsigned long,unsigned long,unsigned long,unsigned long,unsigned long,const wchar_t *);
void * __stdcall SelectObject(void *,void *);
int __stdcall GetTextExtentPoint32W(void *,const wchar_t *,int,VIEW_TEXT_SIZE *);
int __stdcall DeleteObject(void *);
int __stdcall DeleteDC(void *);
]]
local g,k=ffi.load('gdi32'),ffi.load('kernel32')
local dc=g.CreateCompatibleDC(nil)
local fonts={}
local measure=mp.create_osd_overlay('ass-events');measure.hidden=true;measure.compute_bounds=true
local function wide(text)
    local n=k.MultiByteToWideChar(65001,0,text,#text,nil,0)
    local out=ffi.new('wchar_t[?]',n+1)
    k.MultiByteToWideChar(65001,0,text,#text,out,n)
    return out,n
end
local family=wide('Segoe UI')
local function native(text)
    local w,n=wide(text);local size=ffi.new('VIEW_TEXT_SIZE')
    g.GetTextExtentPoint32W(dc,w,n,size)
    return tonumber(size.cx)
end
local function font(size)
    local f=fonts[size]
    if not f then
        f={handle=g.CreateFontW(-math.floor(size+.5),0,0,0,400,0,0,0,1,0,0,5,0,family),ratio=1}
        fonts[size]=f;g.SelectObject(dc,f.handle)
        local sample='Ag0123456789 中文'
        local d=mp.get_property_native('osd-dimensions')
        measure.res_x=d.w;measure.res_y=d.h
        measure.data=string.format('{\\an7\\pos(0,0)\\fnSegoe UI\\fs%g\\bord0\\shad0\\q2}',size)..sample
        local b=measure:update();local w=native(sample)
        if b and w>0 then f.ratio=b.x1/w end
    end
    g.SelectObject(dc,f.handle);return f
end
mp.register_event('shutdown',function()
    g.DeleteDC(dc);for _,f in pairs(fonts) do g.DeleteObject(f.handle) end
end)
return {width=function(text,size)
    if text=='' then return 0 end
    local f=font(size);return native(text)*f.ratio
end}
