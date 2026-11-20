"""Read a test window's presented pixels, without asking mpv to redraw it."""
import ctypes as c,struct
from ctypes import wintypes as wt
from PIL import Image
u,g=c.WinDLL('user32'),c.WinDLL('gdi32')
u.SetProcessDPIAware()
u.GetWindowThreadProcessId.argtypes=[wt.HWND,c.POINTER(wt.DWORD)]
u.GetClassNameW.argtypes=[wt.HWND,wt.LPWSTR,c.c_int]
u.GetWindowRect.argtypes=[wt.HWND,c.POINTER(wt.RECT)]
u.GetClientRect.argtypes=[wt.HWND,c.POINTER(wt.RECT)]
u.ClientToScreen.argtypes=[wt.HWND,c.POINTER(wt.POINT)]
u.GetWindowDC.argtypes=[wt.HWND];u.GetWindowDC.restype=wt.HDC
u.ReleaseDC.argtypes=[wt.HWND,wt.HDC]
u.PrintWindow.argtypes=[wt.HWND,wt.HDC,wt.UINT]
u.SetWindowPos.argtypes=[wt.HWND,wt.HWND,c.c_int,c.c_int,c.c_int,c.c_int,wt.UINT]
g.CreateCompatibleDC.argtypes=[wt.HDC];g.CreateCompatibleDC.restype=wt.HDC
g.CreateCompatibleBitmap.argtypes=[wt.HDC,c.c_int,c.c_int];g.CreateCompatibleBitmap.restype=wt.HBITMAP
g.SelectObject.argtypes=[wt.HDC,wt.HGDIOBJ];g.SelectObject.restype=wt.HGDIOBJ
g.GetDIBits.argtypes=[wt.HDC,wt.HBITMAP,wt.UINT,wt.UINT,c.c_void_p,c.c_void_p,wt.UINT]
g.DeleteObject.argtypes=[wt.HGDIOBJ];g.DeleteDC.argtypes=[wt.HDC]
def window(pid):
    found=[]
    @c.WINFUNCTYPE(wt.BOOL,wt.HWND,wt.LPARAM)
    def enum(w,_):
        value=wt.DWORD();u.GetWindowThreadProcessId(w,c.byref(value))
        if value.value==pid:
            name=c.create_unicode_buffer(128);u.GetClassNameW(w,name,128)
            if name.value=='mpv':found.append(w)
        return True
    u.EnumWindows(enum,0)
    return found[0] if found else None
def capture(w):
    r=wt.RECT();assert u.GetWindowRect(w,c.byref(r));width,height=r.right-r.left,r.bottom-r.top
    dc=u.GetWindowDC(w);mem=g.CreateCompatibleDC(dc);bitmap=g.CreateCompatibleBitmap(dc,width,height);old=g.SelectObject(mem,bitmap)
    try:
        assert u.PrintWindow(w,mem,2)
        header=struct.pack('<IiiHHIIiiII',40,width,-height,1,32,0,width*height*4,0,0,0,0)+bytes(1024)
        pixels=c.create_string_buffer(width*height*4)
        assert g.GetDIBits(mem,bitmap,0,height,pixels,header,0)
        return Image.frombytes('RGB',(width,height),pixels.raw,'raw','BGRX')
    finally:
        g.SelectObject(mem,old);g.DeleteObject(bitmap);g.DeleteDC(mem);u.ReleaseDC(w,dc)

def capture_client(w):
    # Maximized borderless windows still have an invisible resize frame. Pixel
    # oracles use client coordinates, not GetWindowRect's off-screen border.
    for _ in range(10):
        wr,cr,origin=wt.RECT(),wt.RECT(),wt.POINT()
        u.GetWindowRect(w,c.byref(wr));u.GetClientRect(w,c.byref(cr));u.ClientToScreen(w,c.byref(origin))
        image=capture(w);after=wt.RECT();u.GetWindowRect(w,c.byref(after))
        if bytes(wr)!=bytes(after) or image.size!=(wr.right-wr.left,wr.bottom-wr.top):continue
        x,y=origin.x-wr.left,origin.y-wr.top
        return image.crop((x,y,x+cr.right,y+cr.bottom))
    raise AssertionError('Window kept resizing during capture')
