-- Per-window taskbar icons from mpv's decoded frame. No media files or previews
-- are written to disk, and the executable/pinned shortcut icons stay intact.
local ffi=require 'ffi'
ffi.cdef[[
typedef struct { unsigned long size; long width,height; unsigned short planes,bits;
 unsigned long compression,image_size; long xpels,ypels; unsigned long used,important; } TH_BMI;
typedef struct { int icon; unsigned long x,y; void *mask,*color; } TH_ICONINFO;
unsigned long __stdcall GetCurrentProcessId(void);
int __stdcall EnumWindows(int (__stdcall *)(void *,intptr_t),intptr_t);
unsigned long __stdcall GetWindowThreadProcessId(void *,unsigned long *);
int __stdcall GetClassNameA(void *,char *,int);
int __stdcall IsWindow(void *);
unsigned int __stdcall GetDpiForWindow(void *);
int __stdcall GetSystemMetricsForDpi(int,unsigned int);
intptr_t __stdcall SendMessageTimeoutW(void *,unsigned int,uintptr_t,intptr_t,unsigned int,unsigned int,uintptr_t *);
void * __stdcall CreateIconIndirect(const TH_ICONINFO *);
int __stdcall DestroyIcon(void *);
void * __stdcall CreateCompatibleDC(void *);
int __stdcall DeleteDC(void *);
void * __stdcall CreateDIBSection(void *,const TH_BMI *,unsigned int,void **,void *,unsigned long);
void * __stdcall CreateBitmap(int,int,unsigned int,unsigned int,const void *);
void * __stdcall SelectObject(void *,void *);
int __stdcall DeleteObject(void *);
int __stdcall SetStretchBltMode(void *,int);
int __stdcall SetBrushOrgEx(void *,int,int,void *);
int __stdcall StretchDIBits(void *,int,int,int,int,int,int,int,int,const void *,const TH_BMI *,unsigned int,unsigned long);
]]
local u,g,k=ffi.load('user32'),ffi.load('gdi32'),ffi.load('kernel32')
local window,original,owned=nil,nil,{}
local generation,request,retry=0,nil,nil
local function hwnd()
    if window and u.IsWindow(window)~=0 then return window end
    local pid=k.GetCurrentProcessId()
    local cb=ffi.cast('int (__stdcall *)(void *,intptr_t)',function(w)
        local p=ffi.new('unsigned long[1]');u.GetWindowThreadProcessId(w,p)
        if p[0]==pid then
            local name=ffi.new('char[128]');u.GetClassNameA(w,name,128)
            if ffi.string(name)=='mpv' then window=w;return 0 end
        end
        return 1
    end)
    u.EnumWindows(cb,0);cb:free()
    return window
end
local function send(message,kind,icon)
    local w=hwnd();if not w then return nil end
    local result=ffi.new('uintptr_t[1]')
    if u.SendMessageTimeoutW(w,message,kind,icon and ffi.cast('intptr_t',icon) or 0,2,250,result)==0 then return nil end
    return result[0]
end
local function header(w,h)
    local b=ffi.new('TH_BMI');b.size=ffi.sizeof(b);b.width=w;b.height=-h;b.planes=1;b.bits=32
    return b
end
local function make_icon(frame,size)
    local dc=g.CreateCompatibleDC(nil)
    if dc==nil then return end
    local pixels=ffi.new('void *[1]')
    local bitmap=g.CreateDIBSection(dc,header(size,size),0,pixels,nil,0)
    if bitmap==nil then g.DeleteDC(dc);return end
    local previous=g.SelectObject(dc,bitmap)
    ffi.fill(pixels[0],size*size*4)
    g.SetStretchBltMode(dc,4);g.SetBrushOrgEx(dc,0,0,nil)
    -- A square center crop remains recognizable at taskbar icon sizes.
    local side=math.min(frame.w,frame.h)
    local sx,sy=math.floor((frame.w-side)/2),math.floor((frame.h-side)/2)
    local copied=g.StretchDIBits(dc,0,0,size,size,sx,sy,side,side,frame.data,header(frame.stride/4,frame.h),0,0x00CC0020)
    g.SelectObject(dc,previous);g.DeleteDC(dc)
    if copied<=0 then g.DeleteObject(bitmap);return end
    local bytes=ffi.cast('unsigned char *',pixels[0])
    for i=0,size*size-1 do bytes[i*4+3]=255 end
    local maskdata=ffi.new('unsigned char[?]',math.floor((size+15)/16)*2*size)
    local mask=g.CreateBitmap(size,size,1,1,maskdata)
    if mask==nil then g.DeleteObject(bitmap);return end
    local info=ffi.new('TH_ICONINFO');info.icon=1;info.color=bitmap;info.mask=mask
    local icon=u.CreateIconIndirect(info)
    g.DeleteObject(mask);g.DeleteObject(bitmap)
    return icon~=nil and icon or nil
end
local function restore()
    if original and window and u.IsWindow(window)~=0 then
        send(0x80,0,original[1]);send(0x80,1,original[2])
    end
    for _,icon in ipairs(owned) do u.DestroyIcon(icon) end
    owned={}
    mp.set_property_native('user-data/viewer/taskbar-thumbnail',{active=false})
end
local function apply(frame,path)
    local w=hwnd();if not w then return false end
    local dpi=u.GetDpiForWindow(w)
    local small=make_icon(frame,u.GetSystemMetricsForDpi(49,dpi))
    local large=make_icon(frame,u.GetSystemMetricsForDpi(11,dpi))
    if not small or not large then
        if small then u.DestroyIcon(small) end;if large then u.DestroyIcon(large) end
        return false
    end
    if not original then original={ffi.cast('void *',send(0x7F,0) or 0),ffi.cast('void *',send(0x7F,1) or 0)} end
    local ok_small=send(0x80,0,small)~=nil
    local ok_large=send(0x80,1,large)~=nil
    if not ok_small or not ok_large then
        -- Keep any successfully installed handles alive until shutdown.
        owned[#owned+1]=small;owned[#owned+1]=large
        return false
    end
    for _,icon in ipairs(owned) do u.DestroyIcon(icon) end
    owned={small,large}
    mp.set_property_native('user-data/viewer/taskbar-thumbnail',{
        active=true,path=path,width=frame.w,height=frame.h,
        small=tostring(ffi.cast('uintptr_t',small)),large=tostring(ffi.cast('uintptr_t',large)),
        small_size=u.GetSystemMetricsForDpi(49,dpi),large_size=u.GetSystemMetricsForDpi(11,dpi),
    })
    return true
end
local function cancel()
    generation=generation+1
    if retry then retry:kill();retry=nil end
    if request then mp.abort_async_command(request);request=nil end
end
local function capture(token,attempt)
    if token~=generation then return end
    local path=mp.get_property('path','')
    request=mp.command_native_async({'screenshot-raw','video'},function(ok,frame)
        request=nil
        if token~=generation then return end
        local valid=ok and type(frame)=='table' and frame.format=='bgr0' and type(frame.data)=='string'
            and frame.w>0 and frame.h>0 and frame.stride>=frame.w*4 and #frame.data>=frame.stride*frame.h
        local installed=valid and apply(frame,path)
        -- Retry missing/black opening frames, without seeking or changing playback.
        local dark=valid
        if valid then
            for y=1,8 do for x=1,8 do
                local pos=math.floor(frame.h*y/9)*frame.stride+math.floor(frame.w*x/9)*4+1
                local b,gc,r=frame.data:byte(pos,pos+2)
                if b+gc+r>72 then dark=false end
            end end
        end
        if attempt<4 and (not installed or dark) then
            retry=mp.add_timeout(.8,function() retry=nil;capture(token,attempt+1) end)
        end
    end)
end
mp.register_event('start-file',function() cancel();restore() end)
mp.register_event('file-loaded',function()
    cancel();local token=generation
    retry=mp.add_timeout(.25,function() retry=nil;capture(token,1) end)
end)
local last_scale
mp.observe_property('display-hidpi-scale','number',function(_,scale)
    local changed=last_scale~=nil and last_scale~=scale
    last_scale=scale
    if changed and mp.get_property_native('vo-configured',false) then
        cancel();local token=generation
        retry=mp.add_timeout(.25,function() retry=nil;capture(token,1) end)
    end
end)
mp.register_event('shutdown',function() cancel();restore() end)
