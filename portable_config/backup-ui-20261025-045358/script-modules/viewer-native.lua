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
int __stdcall GetMonitorInfoW(void *, VIEW_MONITOR *);
int __stdcall SetWindowPos(VIEW_HWND, VIEW_HWND, int, int, int, int, unsigned int);
void * __stdcall LoadCursorW(void *, const wchar_t *);
uintptr_t __stdcall SetClassLongPtrW(VIEW_HWND, int, intptr_t);
int __stdcall PostMessageW(VIEW_HWND, unsigned int, uintptr_t, intptr_t);
]]
local u = ffi.load('user32')
local k = ffi.load('kernel32')
local M = {}
local window, last_cursor, original_cursor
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
function M.cursor(hand)
    local w=hwnd()
    if not w or last_cursor==hand then return end
    -- IDC_HAND/IDC_ARROW are shared Windows theme cursors, not custom drawings.
    local cursor=u.LoadCursorW(nil,ffi.cast('const wchar_t *',hand and 32649 or 32512))
    if cursor==nil then return end
    local previous=u.SetClassLongPtrW(w,-12,ffi.cast('intptr_t',cursor))
    if not original_cursor then original_cursor=previous end
    last_cursor=hand
    -- Let mpv's window thread update its own cursor via DefWindowProc.
    u.PostMessageW(w,0x20,ffi.cast('uintptr_t',w),0x02000001)
end
function M.fit(aspect,chrome)
    local w=hwnd()
    if not w or not aspect or aspect<=0 then return false end
    local mon=ffi.new('VIEW_MONITOR');mon.cbSize=ffi.sizeof(mon)
    if u.GetMonitorInfoW(u.MonitorFromWindow(w,2),mon)==0 then return false end
    local work=mon.rcWork
    local maxw=math.floor((work.right-work.left)*.88)
    local maxh=math.floor((work.bottom-work.top)*.88)
    local ih=math.min(maxh-chrome,maxw/aspect)
    local width=math.floor(ih*aspect+.5)
    local height=math.floor(ih+.5)+chrome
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
function M.fill_maximized_workarea()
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
end
return M
