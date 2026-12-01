-- The owner thread creates/focuses the EDIT. Lua owns the drawer, filter and
-- outer appearance; Windows owns the UTF-16 text, selection, caret and IME.
local ffi=require 'ffi'
ffi.cdef[[
unsigned int __stdcall RegisterWindowMessageA(const char *);
intptr_t __stdcall SendMessageW(void *,unsigned int,uintptr_t,intptr_t);
int __stdcall GetWindowTextLengthW(void *);
int __stdcall GetWindowTextW(void *,wchar_t *,int);
int __stdcall SetWindowTextW(void *,const wchar_t *);
int __stdcall WideCharToMultiByte(unsigned int,unsigned long,const wchar_t *,int,char *,int,const char *,int *);
]]
local u,k=ffi.load('user32'),ffi.load('kernel32')
local message=u.RegisterWindowMessageA('UMV.PlaylistSearch.v1')
local M={}
local owner,edit,geometry,point
function M.read()
    if not edit then return end
    local n=u.GetWindowTextLengthW(edit)+1
    local wide=ffi.new('wchar_t[?]',n)
    n=u.GetWindowTextW(edit,wide,n)
    if n==0 then return '' end
    local utf8=ffi.new('char[?]',n*3)
    local bytes=k.WideCharToMultiByte(65001,0,wide,n,utf8,n*3,nil,nil)
    return ffi.string(utf8,bytes)
end
function M.begin(x) point=x end
function M.focused()
    return edit and u.SendMessageW(owner,message,ffi.cast('uintptr_t',-2),0)~=0
end
function M.hide()
    if owner and edit then u.SendMessageW(owner,message,0,0) end
    owner,edit,geometry,point=nil,nil,nil,nil
end
function M.place(hwnd,x,y,w,h,font,value)
    if not hwnd or w<=0 then return false end
    local function px(n) return math.floor(n+.5) end
    x,y,w,h,font=px(x),px(y),px(w),px(h),px(font)
    if geometry and x==geometry.x and y==geometry.y and w==geometry.w and h==geometry.h and font==geometry.font then return true end
    local first=not edit
    owner=hwnd
    if first or font~=geometry.font then
        local handle=u.SendMessageW(owner,message,font,0)
        if handle==0 then return false end
        edit=ffi.cast('void *',handle)
    end
    if first then
        local n=k.MultiByteToWideChar(65001,0,value,-1,nil,0)
        local wide=ffi.new('wchar_t[?]',n)
        k.MultiByteToWideChar(65001,0,value,-1,wide,n)
        u.SetWindowTextW(edit,wide)
    end
    if u.SetWindowPos(edit,nil,x,y,w,h,0x0050)==0 then return false end
    geometry={x=x,y=y,w=w,h=h,font=font}
    if first then
        if u.SendMessageW(owner,message,ffi.cast('uintptr_t',-1),0)==0 then return false end
        if point then
            local at=tonumber(u.SendMessageW(edit,0x00D7,0,math.max(0,px(point)-x)))%65536 -- EM_CHARFROMPOS
            u.SendMessageW(edit,0x00B1,at,at) -- EM_SETSEL
        else u.SendMessageW(edit,0x00B1,0,-1) end
        point=nil
    end
    return true
end
return M
