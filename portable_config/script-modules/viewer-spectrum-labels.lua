-- Cache a glyph alpha mask. The chart composites each covered pixel against
-- its actual background, so a glyph crossing the signal boundary has two inks.
local ffi=require 'ffi'
ffi.cdef[[
typedef struct { unsigned int size; int width,height; unsigned short planes,bits; unsigned int compression,image_size; int xppm,yppm; unsigned int used,important; } VS_BITMAPINFO;
typedef struct { long cx,cy; } VS_TEXTSIZE;
void * __stdcall CreateCompatibleDC(void *);
void * __stdcall CreateDIBSection(void *,const VS_BITMAPINFO *,unsigned int,void **,void *,unsigned long);
void * __stdcall CreateFontW(int,int,int,int,int,unsigned long,unsigned long,unsigned long,unsigned long,unsigned long,unsigned long,unsigned long,unsigned long,const wchar_t *);
void * __stdcall SelectObject(void *,void *);
int __stdcall DeleteObject(void *);
int __stdcall DeleteDC(void *);
int __stdcall SetBkMode(void *,int);
unsigned long __stdcall SetTextColor(void *,unsigned long);
int __stdcall TextOutW(void *,int,int,const wchar_t *,int);
int __stdcall GetTextExtentPoint32W(void *,const wchar_t *,int,void *);
]]
local g,k=ffi.load('gdi32'),ffi.load('kernel32')
local function wide(text)
    local n=k.MultiByteToWideChar(65001,0,text,-1,nil,0)
    local w=ffi.new('wchar_t[?]',n);k.MultiByteToWideChar(65001,0,text,-1,w,n);return w
end
local M={}
local linear={}
for i=0,255 do local v=i/255;linear[i]=v<=.04045 and v/12.92 or ((v+.055)/1.055)^2.4 end
function M.ink(red,green,blue)
    -- Choose the greater WCAG contrast ratio, including dark saturated colors.
    local l=.2126*linear[red]+.7152*linear[green]+.0722*linear[blue]
    return (l+.05)^2>=.0525 and 0 or 255
end
function M.pixels(mask,scale,sh,level_top,span,rate)
    local key=table.concat({mask.w,mask.h,scale,sh,level_top,span,rate},':')
    if mask.label_key==key then return mask.label_pixels end
    -- GDI avoids GDI+'s expensive first-use font discovery on drawer opening.
    local dc=g.CreateCompatibleDC(nil);local bits=ffi.new('void *[1]')
    local info=ffi.new('VS_BITMAPINFO');info.size=40;info.width=mask.w;info.height=-mask.h;info.planes=1;info.bits=32
    local bitmap=g.CreateDIBSection(dc,info,0,bits,nil,0);assert(bitmap~=nil)
    local previous=g.SelectObject(dc,bitmap)
    local size=11*scale
    local font=g.CreateFontW(-math.floor(size+.5),0,0,0,600,0,0,0,1,0,0,4,0,wide('Segoe UI'))
    local oldfont=g.SelectObject(dc,font)
    g.SetBkMode(dc,1);g.SetTextColor(dc,0x00ffffff);ffi.fill(bits[0],mask.w*mask.h*4)
    local pad=4*scale;local line=size*1.4
    local labels={
        {string.format('%g kHz',rate/2000),pad,2*scale,0},
        {'0 Hz',pad,sh-line-2*scale,0},
        {'−∞ dBFS',pad,level_top+2*scale,0},
        {'0 dBFS',pad,mask.h-line-2*scale,0},
    }
    for _,v in ipairs(labels) do
        local text=wide(v[1]);local count=0;while text[count]~=0 do count=count+1 end
        local extent=ffi.new('VS_TEXTSIZE');g.GetTextExtentPoint32W(dc,text,count,extent)
        local x=v[4]==2 and mask.w-pad-extent.cx or v[2]
        g.TextOutW(dc,math.floor(x),math.floor(v[3]),text,count)
    end
    local data=ffi.cast('unsigned char *',bits[0]);local pixels={}
    for i=0,mask.w*mask.h-1 do
        local a=tonumber(data[i*4]);if a>0 then pixels[#pixels+1]={i*4,a/255} end
    end
    g.SelectObject(dc,oldfont);g.SelectObject(dc,previous);g.DeleteObject(font);g.DeleteObject(bitmap);g.DeleteDC(dc)
    mask.label_pixels=pixels;mask.label_key=key;return pixels
end
return M
