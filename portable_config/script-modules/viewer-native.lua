-- Native Windows operations scoped to this mpv process only.
local ffi = require 'ffi'
ffi.cdef[[
typedef void *VIEW_HWND;
typedef struct { long left, top, right, bottom; } VIEW_RECT;
typedef struct { long x, y; } VIEW_POINT;
typedef struct { unsigned long cbSize; VIEW_RECT rcMonitor; VIEW_RECT rcWork; unsigned long dwFlags; } VIEW_MONITOR;
unsigned long __stdcall GetCurrentProcessId(void);
int __stdcall EnumWindows(int (__stdcall *callback)(VIEW_HWND, intptr_t), intptr_t);
unsigned long __stdcall GetWindowThreadProcessId(VIEW_HWND, unsigned long *);
int __stdcall GetClassNameA(VIEW_HWND, char *, int);
int __stdcall IsWindow(VIEW_HWND);
int __stdcall GetWindowRect(VIEW_HWND, VIEW_RECT *);
int __stdcall GetClientRect(VIEW_HWND, VIEW_RECT *);
int __stdcall ClientToScreen(VIEW_HWND, VIEW_POINT *);
int __stdcall IsZoomed(VIEW_HWND);
void * __stdcall MonitorFromWindow(VIEW_HWND, unsigned long);
void * __stdcall MonitorFromPoint(VIEW_POINT, unsigned long);
unsigned int __stdcall GetDpiForSystem(void);
int __stdcall GetMonitorInfoW(void *, VIEW_MONITOR *);
int __stdcall SetWindowPos(VIEW_HWND, VIEW_HWND, int, int, int, int, unsigned int);
void * __stdcall LoadCursorW(void *, const wchar_t *);
void * __stdcall LoadImageW(void *, const wchar_t *, unsigned int, int, int, unsigned int);
int __stdcall DestroyCursor(void *);
unsigned int __stdcall GetDpiForWindow(VIEW_HWND);
int __stdcall GetSystemMetricsForDpi(int, unsigned int);
int __stdcall MultiByteToWideChar(unsigned int, unsigned long, const char *, int, wchar_t *, int);
uintptr_t __stdcall SetClassLongPtrW(VIEW_HWND, int, intptr_t);
unsigned int __stdcall RegisterWindowMessageW(const wchar_t *);
int __stdcall PostMessageW(VIEW_HWND, unsigned int, uintptr_t, intptr_t);
int __stdcall GetCursorPos(VIEW_POINT *);
]]
local u = ffi.load('user32')
local k = ffi.load('kernel32')
local image_fit=assert(loadfile(mp.find_config_file('script-modules/viewer-image-fit.lua')))()
local M = {}
local window, last_cursor, original_cursor
local cursors={}
local function wide(text)
    local n=k.MultiByteToWideChar(65001,0,text,-1,nil,0)
    local out=ffi.new('wchar_t[?]',n)
    k.MultiByteToWideChar(65001,0,text,-1,out,n)
    return out
end
local function hwnd()
    if window and u.IsWindow(window)~=0 then return window end
    local pid=k.GetCurrentProcessId()
    local cb=ffi.cast('int (__stdcall *)(VIEW_HWND, intptr_t)',function(w)
        local p=ffi.new('unsigned long[1]')
        u.GetWindowThreadProcessId(w,p)
        if p[0]==pid then
            local name=ffi.new('char[128]')
            u.GetClassNameA(w,name,128)
            mp.msg.debug('Window class: '..ffi.string(name))
            if ffi.string(name):lower()=='mpv' then window=w;return 0 end
        end
        return 1
    end)
    u.EnumWindows(cb,0);cb:free()
    return window
end
function M.cursor(kind)
    local w=hwnd()
    if not w then return end
    kind=kind or 'arrow'
    local dpi=u.GetDpiForWindow(w)
    local key=kind..':'..tonumber(dpi)
    if last_cursor==key then return end
    local cursor
    if kind=='arrow' or kind=='hand' or kind=='text' then
        -- Stock Windows cursors retain the user's pointer theme and size.
        local stock=kind=='hand' and 32649 or kind=='text' and 32513 or 32512
        cursor=u.LoadCursorW(nil,ffi.cast('const wchar_t *',stock))
    else
        if not cursors[key] then
            local path=mp.find_config_file('cursors/'..kind..'.cur')
            local size=u.GetSystemMetricsForDpi(13,dpi)
            if path then cursors[key]=u.LoadImageW(nil,wide(path),2,size,size,0x10) end
        end
        cursor=cursors[key]
    end
    if cursor==nil then return end
    local previous=u.SetClassLongPtrW(w,-12,ffi.cast('intptr_t',cursor))
    if not original_cursor then original_cursor=previous end
    last_cursor=key
    mp.set_property_native('user-data/viewer/cursor',kind)
    mp.set_property('user-data/viewer/cursor-handle',tostring(ffi.cast('uintptr_t',cursor)))
    -- Let mpv's window thread update its own cursor via DefWindowProc.
    u.PostMessageW(w,0x20,ffi.cast('uintptr_t',w),0x02000001)
end
function M.display_scale()
    local w=hwnd()
    return tonumber(w and u.GetDpiForWindow(w) or u.GetDpiForSystem())/96
end
function M.prepare_image_window(width,height)
    if not width or not height or width<=0 or height<=0 then return end
    local w=hwnd()
    local monitor
    if w then
        monitor=u.MonitorFromWindow(w,2)
    else
        local point=ffi.new('VIEW_POINT');u.GetCursorPos(point)
        monitor=u.MonitorFromPoint(point,2)
    end
    local mon=ffi.new('VIEW_MONITOR');mon.cbSize=ffi.sizeof(mon)
    if u.GetMonitorInfoW(monitor,mon)==0 then return end
    local mw,mh=mon.rcMonitor.right-mon.rcMonitor.left,mon.rcMonitor.bottom-mon.rcMonitor.top
    -- Before the VO exists, display-width and display-height are unavailable.
    mp.set_property_native('user-data/viewer/image-screen',{w=mw,h=mh})
    if mp.get_property_native('user-data/viewer/window-fitted',false) then return end
    if mp.get_property('geometry','')~='' then
        mp.set_property_native('user-data/viewer/window-fitted',true)
        return
    end
    if mp.get_property_native('fullscreen') or mp.get_property_native('window-maximized') then return end
    local dpi=w and u.GetDpiForWindow(w) or u.GetDpiForSystem()
    local chrome=math.floor(84*tonumber(dpi)/96+.5)
    local cropped=image_fit.edge(width,height,image_fit.limit(mw),image_fit.limit(mh))
    local aspect,preferred=image_fit.window(width,height,cropped)
    local area=cropped and mon.rcMonitor or mon.rcWork
    local maxw=(area.right-area.left)*(cropped and .70 or .88)
    local maxh=(area.bottom-area.top)*(cropped and .80 or .88)-chrome
    local ih=math.min(preferred or math.huge,maxh,maxw/aspect)
    local ww,hh=math.floor(ih*aspect+.5),math.floor(ih+.5)+chrome
    -- Set the creation size before VO exists, never size from the square packet.
    mp.set_property('geometry',string.format('%dx%d',ww,hh))
    mp.set_property_native('user-data/viewer/window-fitted',true)
    return {w=ww,h=hh,par=1}
end
function M.fit(aspect,chrome,preferred_height,max_width_ratio,max_height_ratio)
    local w=hwnd()
    if not w or not aspect or aspect<=0 then return false end
    local mon=ffi.new('VIEW_MONITOR');mon.cbSize=ffi.sizeof(mon)
    if u.GetMonitorInfoW(u.MonitorFromWindow(w,2),mon)==0 then return false end
    local work=mon.rcWork
    local monitor=mon
    local frame_w=ffi.new('VIEW_RECT')
    local client=ffi.new('VIEW_RECT')
    u.GetWindowRect(w,frame_w);u.GetClientRect(w,client)
    local extra_w=(frame_w.right-frame_w.left)-(client.right-client.left)
    local extra_h=(frame_w.bottom-frame_w.top)-(client.bottom-client.top)
    local monitor_w=monitor.rcMonitor.right-monitor.rcMonitor.left
    local monitor_h=monitor.rcMonitor.bottom-monitor.rcMonitor.top
    local work_w=work.right-work.left;local work_h=work.bottom-work.top
    local maxw=math.floor((max_width_ratio and monitor_w or work_w)*(max_width_ratio or .88))-extra_w
    local maxh=math.floor((max_height_ratio and monitor_h or work_h)*(max_height_ratio or .88))-extra_h-chrome
    local ih=math.min(preferred_height or math.huge,maxh,maxw/aspect)
    local width=math.floor(ih*aspect+.5)
    local height=math.floor(ih+.5)+chrome
    local scene=package.loaded['viewer-scene']
    if scene and scene.enabled then
        mp.set_property('geometry',string.format('%dx%d',width,height))
        return true
    end
    local wr,cr=ffi.new('VIEW_RECT'),ffi.new('VIEW_RECT')
    u.GetWindowRect(w,wr);u.GetClientRect(w,cr)
    width=width+(wr.right-wr.left)-(cr.right-cr.left)
    height=height+(wr.bottom-wr.top)-(cr.bottom-cr.top)
    local x=math.floor(work.left+((work.right-work.left)-width)/2)
    local y=math.floor(work.top+((work.bottom-work.top)-height)/2)
    local result=u.SetWindowPos(w,nil,x,y,width,height,0x0014)~=0
    mp.msg.debug(string.format('Fit window %dx%d at %d,%d: %s',width,height,x,y,tostring(result)))
    return result
end
M.handle=hwnd
local caption_drag_message=u.RegisterWindowMessageW(wide('UMV.BeginCaptionDrag.v1'))
function M.begin_drag()
    local w=hwnd()
    return w and caption_drag_message~=0 and u.PostMessageW(w,caption_drag_message,0,0)~=0
end
function M.fill_maximized_workarea()
    local scene=package.loaded['viewer-scene']
    if scene and scene.enabled then return true end
    local w=hwnd()
    if not w or u.IsZoomed(w)==0 then return false end
    local mon=ffi.new('VIEW_MONITOR');mon.cbSize=ffi.sizeof(mon)
    if u.GetMonitorInfoW(u.MonitorFromWindow(w,2),mon)==0 then return false end
    local wr,cr,origin=ffi.new('VIEW_RECT'),ffi.new('VIEW_RECT'),ffi.new('VIEW_POINT')
    if u.GetWindowRect(w,wr)==0 or u.GetClientRect(w,cr)==0 or u.ClientToScreen(w,origin)==0 then return false end
    local area=mon.rcWork
    local cw,ch=cr.right-cr.left,cr.bottom-cr.top
    local aw,ah=area.right-area.left,area.bottom-area.top
    if origin.x==area.left and origin.y==area.top and cw==aw and ch==ah then return true end
    -- Account for Windows' invisible resize frame on ALL four sides. mpv's
    -- borderless maximize can otherwise subtract this frame from client size.
    local x=area.left-(origin.x-wr.left)
    local y=area.top-(origin.y-wr.top)
    local width=aw+(wr.right-wr.left)-cw
    local height=ah+(wr.bottom-wr.top)-ch
    -- Avoid reapplying mpv's incorrect maximum track-size clamp to the
    -- already validated monitor work area (SWP_NOSENDCHANGING).
    return u.SetWindowPos(w,nil,x,y,width,height,0x0414)~=0
end
function M.restore()
    if window and original_cursor and u.IsWindow(window)~=0 then
        u.SetClassLongPtrW(window,-12,ffi.cast('intptr_t',original_cursor))
        u.PostMessageW(window,0x20,ffi.cast('uintptr_t',window),0x02000001)
    end
    for _,cursor in pairs(cursors) do if cursor~=nil then u.DestroyCursor(cursor) end end
end
return M
