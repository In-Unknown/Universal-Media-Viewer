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
long viewer_taskbar_identity(void *,int,const wchar_t *);
int viewer_taskbar_name(void *,int,const wchar_t *,wchar_t *,int,wchar_t *,int,int *,wchar_t *,int);
void viewer_taskbar_name_remove(void *);
int __stdcall WideCharToMultiByte(unsigned int,unsigned long,const wchar_t *,int,char *,int,const char *,int *);
]]
local u,g,k=ffi.load('user32'),ffi.load('gdi32'),ffi.load('kernel32')
local group_library=mp.find_config_file('windows/viewer-taskbar-group-v3.dll'):gsub('/','\\')
local shell_group=ffi.load(group_library)
local window,original,owned=nil,nil,{}
local generation,request,retry,opening=0,nil,nil,nil
local capture_image=assert(loadfile(mp.find_config_file('script-modules/viewer-image-capture.lua')))()
local category='video'
local kind_ids={video=1,audio=2,image=3}
local app_ids={video='mpv.Viewer.Video',audio='mpv.Viewer.Audio',image='mpv.Viewer.Image'}
local group_kind,group_window,group_icon_path
local last_label_state
local actual_app_id
local function wide(path)
    local n=k.MultiByteToWideChar(65001,0,path,-1,nil,0)
    local value=ffi.new('wchar_t[?]',n);k.MultiByteToWideChar(65001,0,path,-1,value,n)
    return value
end
local function destroy(icons)
    for _,icon in ipairs(icons or {}) do u.DestroyIcon(icon) end
end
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
    local radius=size*.16
    for y=0,size-1 do for x=0,size-1 do
        local dx=math.max(radius-(x+.5),x+.5-(size-radius),0)
        local dy=math.max(radius-(y+.5),y+.5-(size-radius),0)
        local alpha=math.max(0,math.min(1,radius+.5-math.sqrt(dx*dx+dy*dy)))
        local i=(y*size+x)*4
        for c=0,2 do bytes[i+c]=math.floor(bytes[i+c]*alpha+.5) end
        bytes[i+3]=math.floor(alpha*255+.5)
    end end
    local maskdata=ffi.new('unsigned char[?]',math.floor((size+15)/16)*2*size)
    local mask=g.CreateBitmap(size,size,1,1,maskdata)
    if mask==nil then g.DeleteObject(bitmap);return end
    local info=ffi.new('TH_ICONINFO');info.icon=1;info.color=bitmap;info.mask=mask
    local icon=u.CreateIconIndirect(info)
    g.DeleteObject(mask);g.DeleteObject(bitmap)
    return icon~=nil and icon or nil
end
local function restore()
    if window then shell_group.viewer_taskbar_name_remove(window) end
    if original and window and u.IsWindow(window)~=0 then
        send(0x80,0,original[1]);send(0x80,1,original[2])
    end
    destroy(owned)
    owned={}
    mp.set_property_native('user-data/viewer/taskbar-thumbnail',{active=false})
end
local function utf8(value)
    local n=k.WideCharToMultiByte(65001,0,value,-1,nil,0,nil,nil)
    local result=ffi.new('char[?]',n);k.WideCharToMultiByte(65001,0,value,-1,result,n,nil,nil)
    return ffi.string(result)
end
local function update_name()
    local w=hwnd();local file=mp.get_property('filename','')
    if not w or file=='' or not group_kind then return end
    local full,label=ffi.new('wchar_t[32768]'),ffi.new('wchar_t[4096]')
    local width=ffi.new('int[1]')
    local app_id=ffi.new('wchar_t[128]')
    local count=shell_group.viewer_taskbar_name(w,kind_ids[group_kind],wide(file),full,32768,label,4096,width,app_id,128)
    if count<0 then mp.msg.warn('Taskbar group name failed: '..tonumber(count));return end
    actual_app_id=utf8(app_id)
    local state={filename=file,full=utf8(full),label=utf8(label),count=count,width=tonumber(width[0]),kind=category,app_id=actual_app_id}
    local key=state.kind..':'..state.full..':'..state.label..':'..state.width
    if key~=last_label_state then
        mp.set_property_native('user-data/viewer/taskbar-label',state);last_label_state=key
        local thumbnail=mp.get_property_native('user-data/viewer/taskbar-thumbnail')
        if thumbnail and thumbnail.active then thumbnail.app_id=actual_app_id;mp.set_property_native('user-data/viewer/taskbar-thumbnail',thumbnail) end
    end
end
local function identity()
    local w=hwnd();if not w then return false end
    if group_kind==category and group_window==w then return true end
    local path=mp.find_config_file('icons/groups/'..category..'.ico')
    if not path then return false end
    path=path:gsub('/','\\')
    local result=shell_group.viewer_taskbar_identity(w,kind_ids[category],wide(group_library..',-'..(100+kind_ids[category])))
    if result<0 then mp.msg.warn('Taskbar identity failed: '..tonumber(result));return false end
    group_kind=category;group_window=w;group_icon_path=path
    return true
end
local function install(small,large,state)
    if not small or not large then
        if small then u.DestroyIcon(small) end;if large then u.DestroyIcon(large) end
        return false
    end
    if not original then original={ffi.cast('void *',send(0x7F,0) or 0),ffi.cast('void *',send(0x7F,1) or 0)} end
    local identified=identity()
    local ok_small=send(0x80,0,small)~=nil
    local ok_large=send(0x80,1,large)~=nil
    if not ok_small or not ok_large then
        -- Keep any successfully installed handles alive until shutdown.
        owned[#owned+1]=small;owned[#owned+1]=large
        return false
    end
    destroy(owned)
    owned={small,large}
    state.active=true
    state.small=tostring(ffi.cast('uintptr_t',small));state.large=tostring(ffi.cast('uintptr_t',large))
    state.app_id=identified and (actual_app_id or app_ids[category]) or nil
    state.family_id=identified and app_ids[category] or nil
    state.group_icon=identified and group_icon_path or nil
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
    local name=wide(path)
    return install(u.LoadImageW(nil,name,1,small,small,0x10),u.LoadImageW(nil,name,1,large,large,0x10),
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
local function source_cover(token)
    local worker=mp.find_config_file('windows/cover-worker.exe')
    if not worker then return end
    local path=mp.get_property('path','')
    request=mp.command_native_async({name='subprocess',playback_only=false,capture_stdout=true,
        args={worker,'--icon',path}},function(ok,result)
        if token~=generation then return end;request=nil
        if ok and result and result.status==0 and result.stdout~='' then file_icon(result.stdout,'cover') end
    end)
end
local function capture(token,attempt)
    if token~=generation then return end
    -- A tiled image's loading canvas is not a thumbnail. Use the source
    -- overview, independent of decode time, zoom, margins and viewport crop.
    if category=='image' and mp.get_property_native('user-data/viewer/image-stream',{}).active then
        source_cover(token);return
    end
    local path=mp.get_property('path','')
    request=capture_image(function(ok,frame)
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
    -- Wait for decoded tracks before choosing the initial group.
    cancel()
end)
mp.register_event('file-loaded',function()
    cancel();category=media.mode()
    if #owned==0 or group_kind~=category then fallback() end
    -- Taskbar accessibility is cross-process. Measure captions on its own
    -- refresh timer so the Shell never holds up this script's file-loaded work.
    local token=generation
    if category=='audio' then source_cover(token)
    else retry=mp.add_timeout(.25,function() retry=nil;capture(token,1) end) end
end)
local last_scale
mp.observe_property('display-hidpi-scale','number',function(_,scale)
    local changed=last_scale~=nil and last_scale~=scale
    last_scale=scale
    if changed and mp.get_property_native('vo-configured',false) then
        cancel();fallback();local token=generation
        if category=='audio' then source_cover(token)
        else retry=mp.add_timeout(.25,function() retry=nil;capture(token,1) end) end
    end
end)
-- Shell decides whether buttons are actually combined. The AppID/relaunch icon
-- represents the group; WM_SETICON above remains the individual file's cover.
-- Refresh names/available text width at a modest rate across processes. Only
-- a changed label is written to Shell; file content icons are never recaptured.
mp.add_periodic_timer(.75,update_name)
mp.register_event('shutdown',function() cancel();restore() end)
