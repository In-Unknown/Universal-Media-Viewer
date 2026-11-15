-- Per-window content icons with SVG-derived category fallbacks while loading.
local ffi=require 'ffi'
local media=assert(loadfile(mp.find_config_file('script-modules/viewer-media.lua')))()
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
void * __stdcall LoadImageW(void *,const wchar_t *,unsigned int,int,int,unsigned int);
int __stdcall MultiByteToWideChar(unsigned int,unsigned long,const char *,int,wchar_t *,int);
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
local generation,request,retry,opening=0,nil,nil,nil
local category='video'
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
local function install(small,large,state)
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
    state.active=true
    state.small=tostring(ffi.cast('uintptr_t',small));state.large=tostring(ffi.cast('uintptr_t',large))
    mp.set_property_native('user-data/viewer/taskbar-thumbnail',state)
    return true
end
local function sizes()
    local w=hwnd();if not w then return end
    local dpi=u.GetDpiForWindow(w)
    return u.GetSystemMetricsForDpi(49,dpi),u.GetSystemMetricsForDpi(11,dpi)
end
local function file_icon(path,source)
    local small,large=sizes();if not small then return false end
    if not path then return false end
    local n=k.MultiByteToWideChar(65001,0,path,-1,nil,0)
    local wide=ffi.new('wchar_t[?]',n);k.MultiByteToWideChar(65001,0,path,-1,wide,n)
    return install(u.LoadImageW(nil,wide,1,small,small,0x10),u.LoadImageW(nil,wide,1,large,large,0x10),
        {kind=category,source=source,path=mp.get_property('path',''),small_size=small,large_size=large})
end
local function fallback() return file_icon(mp.find_config_file('icons/'..category..'.ico'),'fallback') end
local function apply(frame,path)
    local small,large=sizes();if not small then return false end
    return install(make_icon(frame,small),make_icon(frame,large),
        {kind=category,source='content',path=path,width=frame.w,height=frame.h,small_size=small,large_size=large})
end
local function path_category()
    local ext=mp.get_property('path',''):lower():match('%.([^./\\]+)$')
    if media.image_path(mp.get_property('path','')) then return 'image' end
    for _,v in ipairs(mp.get_property_native('video-exts',{}) or {}) do if ext==v then return 'video' end end
    for _,v in ipairs(mp.get_property_native('audio-exts',{}) or {}) do if ext==v then return 'audio' end end
    return 'video'
end
local function cancel()
    generation=generation+1
    if opening then opening:kill();opening=nil end
    if retry then retry:kill();retry=nil end
    if request then mp.abort_async_command(request);request=nil end
end
local function capture(token,attempt)
    if token~=generation then return end
    local path=mp.get_property('path','')
    request=mp.command_native_async({'screenshot-raw','video'},function(ok,frame)
        if token~=generation then return end
        request=nil
        local valid=ok and type(frame)=='table' and frame.format=='bgr0' and type(frame.data)=='string'
            and frame.w>0 and frame.h>0 and frame.stride>=frame.w*4 and #frame.data>=frame.stride*frame.h
        -- Retry missing/black opening frames, without seeking or changing playback.
        local dark=valid
        if valid then
            for y=1,8 do for x=1,8 do
                local pos=math.floor(frame.h*y/9)*frame.stride+math.floor(frame.w*x/9)*4+1
                local b,gc,r=frame.data:byte(pos,pos+2)
                if b+gc+r>72 then dark=false end
            end end
        end
        -- Keep the category icon during black opening frames. A black image is
        -- legitimate content; only video retries skip such frames.
        local installed=valid and (category=='image' or not dark) and apply(frame,path)
        if attempt<4 and (not installed or dark) then
            retry=mp.add_timeout(.8,function() retry=nil;capture(token,attempt+1) end)
        elseif not installed and category=='video' then
            local worker=mp.find_config_file('windows/cover-worker.exe')
            if worker then
                request=mp.command_native_async({name='subprocess',playback_only=false,capture_stdout=true,
                    args={worker,'--icon',path}},function(success,result)
                    if token~=generation then return end;request=nil
                    if success and result and result.status==0 and result.stdout~='' then file_icon(result.stdout,'cover') end
                end)
            end
        end
    end)
end
mp.register_event('start-file',function()
    cancel();category=path_category()
    if not fallback() then
        local attempts=0
        opening=mp.add_periodic_timer(.05,function()
            attempts=attempts+1
            if fallback() or attempts>=100 then opening:kill();opening=nil end
        end)
    end
end)
mp.register_event('file-loaded',function()
    cancel();category=media.mode();fallback();local token=generation
    if category~='audio' then retry=mp.add_timeout(.25,function() retry=nil;capture(token,1) end) end
end)
local last_scale
mp.observe_property('display-hidpi-scale','number',function(_,scale)
    local changed=last_scale~=nil and last_scale~=scale
    last_scale=scale
    if changed and mp.get_property_native('vo-configured',false) then
        cancel();fallback();local token=generation
        if category~='audio' then retry=mp.add_timeout(.25,function() retry=nil;capture(token,1) end) end
    end
end)
mp.register_event('shutdown',function() cancel();restore() end)
