-- GDI+ renders only small rotating covers. The full-window gradient is cached.
-- Raw overlays read stable native memory; no frame files or child processes.
local ffi=require 'ffi'
ffi.cdef[[
typedef struct { unsigned int version; void *callback; int thread,codecs; } VA_START;
int __stdcall GdiplusStartup(uintptr_t *,const VA_START *,void *);
void __stdcall GdiplusShutdown(uintptr_t);
int __stdcall GdipLoadImageFromFile(const wchar_t *,void **);
int __stdcall GdipGetImageWidth(void *,unsigned int *);
int __stdcall GdipGetImageHeight(void *,unsigned int *);
int __stdcall GdipDisposeImage(void *);
int __stdcall GdipCreateBitmapFromScan0(int,int,int,int,unsigned char *,void **);
int __stdcall GdipGetImageGraphicsContext(void *,void **);
int __stdcall GdipDeleteGraphics(void *);
int __stdcall GdipGraphicsClear(void *,unsigned int);
int __stdcall GdipSetInterpolationMode(void *,int);
int __stdcall GdipSetSmoothingMode(void *,int);
int __stdcall GdipSetPixelOffsetMode(void *,int);
int __stdcall GdipResetWorldTransform(void *);
int __stdcall GdipTranslateWorldTransform(void *,float,float,int);
int __stdcall GdipRotateWorldTransform(void *,float,int);
int __stdcall GdipDrawImageRectRectI(void *,void *,int,int,int,int,int,int,int,int,int,void *,void *,void *);
int __stdcall GdipDrawImageRectRect(void *,void *,float,float,float,float,float,float,float,float,int,void *,void *,void *);
int __stdcall GdipCreatePath(int,void **);
int __stdcall GdipAddPathEllipse(void *,float,float,float,float);
int __stdcall GdipDeletePath(void *);
int __stdcall GdipSetClipPath(void *,void *,int);
int __stdcall GdipSetClipRect(void *,float,float,float,float,int);
int __stdcall GdipResetClip(void *);
int __stdcall GdipCreateSolidFill(unsigned int,void **);
int __stdcall GdipFillRectangleI(void *,void *,int,int,int,int);
int __stdcall GdipFillEllipse(void *,void *,float,float,float,float);
int __stdcall GdipAddPathLine(void *,float,float,float,float);
int __stdcall GdipClosePathFigure(void *);
int __stdcall GdipFillPath(void *,void *,void *);
int __stdcall GdipDeleteBrush(void *);
int __stdcall MultiByteToWideChar(unsigned int,unsigned long,const char *,int,wchar_t *,int);
]]
local g,k=ffi.load('gdiplus'),ffi.load('kernel32')
local token=ffi.new('uintptr_t[1]');local init=ffi.new('VA_START');init.version=1
assert(g.GdiplusStartup(token,init,nil)==0,'GDI+ initialization failed')
local M={stats={uploads={},removals={}}};local surfaces,images,visible={},{},{}
local frame,obstacles
function M.begin_frame(blocks) frame={};obstacles=blocks end
function M.end_frame()
    for id in pairs(visible) do if not frame[id] then M.hide(id) end end
    frame=nil
end
local function pointer() return ffi.new('void *[1]') end
local function wide(s)
    local n=k.MultiByteToWideChar(65001,0,s,-1,nil,0);local w=ffi.new('wchar_t[?]',n)
    k.MultiByteToWideChar(65001,0,s,-1,w,n);return w
end
local function release(s)
    if s then g.GdipDeleteGraphics(s.g);g.GdipDisposeImage(s.bitmap) end
end
local function surface(id,w,h)
    w,h=math.max(1,math.floor(w)),math.max(1,math.floor(h))
    local s=surfaces[id]
    if s and s.w==w and s.h==h then return s end
    M.hide(id);release(s)
    local bytes=ffi.new('unsigned char[?]',w*h*4);local b,ctx=pointer(),pointer()
    assert(g.GdipCreateBitmapFromScan0(w,h,w*4,0xE200B,bytes,b)==0)
    g.GdipGetImageGraphicsContext(b[0],ctx)
    s={w=w,h=h,bytes=bytes,bitmap=b[0],g=ctx[0]};surfaces[id]=s
    g.GdipSetInterpolationMode(s.g,5);g.GdipSetSmoothingMode(s.g,4);g.GdipSetPixelOffsetMode(s.g,4)
    return s
end
local function show(id,s,x,y)
    local address=string.format('%.0f',tonumber(ffi.cast('uintptr_t',s.bytes)))
    mp.commandv('overlay-add',id,math.floor(x),math.floor(y),'&'..address,0,'bgra',s.w,s.h,s.w*4)
    visible[id]=true;if frame then frame[id]=true end
    M.stats.uploads[tostring(id)]=(M.stats.uploads[tostring(id)] or 0)+1
end
function M.hide(id)
    if visible[id] then mp.commandv('overlay-remove',id);visible[id]=nil;M.stats.removals[tostring(id)]=(M.stats.removals[tostring(id)] or 0)+1 end
end
function M.retain(id) if frame and visible[id] then frame[id]=true end end
function M.progress(w,base,thickness,fraction,accent,scale,interactive,pressed)
    local height=math.ceil(16*scale);local y=math.floor(base-height/2)
    local s=surface(46,w,height);local fill=w*fraction
    local radius=interactive and (pressed and 6.5 or 5.5)*scale or 0
    local key=table.concat({w,base,thickness,fill,table.concat(accent,','),radius},':')
    for _,b in ipairs(obstacles or {}) do key=key..':'..table.concat({b.x,b.y,b.w,b.h},',') end
    if s.render_key==key then if not visible[46] then show(46,s,0,y) elseif frame then frame[46]=true end;return end
    ffi.fill(s.bytes,s.w*s.h*4)
    local top=base-thickness/2;local bottom=base+thickness/2
    for yy=0,s.h-1 do
        local py=y+yy;local coverage=math.max(0,math.min(py+1,bottom)-math.max(py,top))
        for xx=0,s.w-1 do
            local k=(yy*s.w+xx)*4
            if coverage>0 then
                local completed=math.max(0,math.min(1,fill-xx))
                local t=fill>0 and math.min(1,(xx+.5)/fill) or 0
                for c=0,2 do
                    local v=accent[3-c]
                    local color=v*.20*(1-completed)+(v*(.42+.58*t)+8)*completed
                    s.bytes[k+c]=math.floor(color*coverage+.5)
                end
                s.bytes[k+3]=math.floor(255*coverage+.5)
            end
            if radius>0 and math.abs(xx-fill)<radius+1 then
                local d=math.sqrt((xx+.5-fill)^2+(py+.5-base)^2)
                local a=math.max(0,math.min(1,radius+.5-d))
                if a>0 then
                    for c=0,2 do s.bytes[k+c]=math.floor(255*a+s.bytes[k+c]*(1-a)+.5) end
                    s.bytes[k+3]=math.floor(255*a+s.bytes[k+3]*(1-a)+.5)
                end
            end
        end
    end
    for _,b in ipairs(obstacles or {}) do
        local l,r=math.max(0,math.floor(b.x)),math.min(s.w,math.ceil(b.x+b.w))
        local t,bottom=math.max(0,math.floor(b.y-y)),math.min(s.h,math.ceil(b.y+b.h-y))
        if r>l then for row=t,bottom-1 do ffi.fill(s.bytes+(row*s.w+l)*4,(r-l)*4) end end
    end
    s.render_key=key;show(46,s,0,y)
end
function M.background(w,h)
    local s=surface(40,w,h)
    if not s.ready then
        for y=0,s.h-1,8 do
            local v=math.floor(72-27*y/s.h);local b=pointer()
            g.GdipCreateSolidFill(0xff000000+v*0x10101,b)
            g.GdipFillRectangleI(s.g,b[0],0,y,s.w,8);g.GdipDeleteBrush(b[0])
        end
        s.ready=true
    end
    show(40,s,0,0)
end
function M.image(path)
    if images[path] then return images[path] end
    local p=pointer();if g.GdipLoadImageFromFile(wide(path),p)~=0 then return nil end
    local w,h=ffi.new('unsigned int[1]'),ffi.new('unsigned int[1]')
    g.GdipGetImageWidth(p[0],w);g.GdipGetImageHeight(p[0],h)
    local im={image=p[0],w=tonumber(w[0]),h=tonumber(h[0])};images[path]=im;return im
end
function M.release_image(path)
    local im=images[path];if im then g.GdipDisposeImage(im.image);images[path]=nil end
end
function M.spectrum(tiles,position,bounds,revision)
    local s=surface(45,bounds.w,bounds.h);local ctx=s.g
    local key=table.concat({bounds.x,bounds.y,bounds.w,bounds.h,position,revision},':')
    for _,b in ipairs(obstacles or {}) do key=key..':'..table.concat({b.x,b.y,b.w,b.h},',') end
    if s.render_key==key then
        if not visible[45] then show(45,s,bounds.x,bounds.y) elseif frame then frame[45]=true end
        return
    end
    g.GdipResetWorldTransform(ctx);g.GdipResetClip(ctx);g.GdipGraphicsClear(ctx,0xff111117)
    for _,b in ipairs(obstacles or {}) do g.GdipSetClipRect(ctx,b.x-bounds.x,b.y-bounds.y,b.w,b.h,4) end
    local left,right=position-15,position+15
    for _,tile in ipairs(tiles) do
        local lo,hi=math.max(left,tile.start),math.min(right,tile.start+tile.duration)
        local im=M.image(tile.path)
        if im and hi>lo then
            local dx=(lo-left)/30*s.w;local dw=(hi-lo)/30*s.w
            local sx=(lo-tile.start)/tile.duration*im.w;local sw=(hi-lo)/tile.duration*im.w
            g.GdipDrawImageRectRect(ctx,im.image,dx,0,dw,s.h,sx,0,sw,im.h,2,nil,nil,nil)
        end
    end
    local b=pointer();g.GdipCreateSolidFill(0xb0ffffff,b)
    g.GdipFillRectangleI(ctx,b[0],math.floor(s.w/2),0,math.max(1,math.floor(s.w/400)),s.h);g.GdipDeleteBrush(b[0])
    -- Native bitmaps are above ASS; clear menu cutouts rather than painting black.
    for _,b in ipairs(obstacles or {}) do
        local x0,x1=math.max(0,math.floor(b.x-bounds.x)),math.min(s.w,math.ceil(b.x+b.w-bounds.x))
        local y0,y1=math.max(0,math.floor(b.y-bounds.y)),math.min(s.h,math.ceil(b.y+b.h-bounds.y))
        if x1>x0 then for y=y0,y1-1 do ffi.fill(s.bytes+(y*s.w+x0)*4,(x1-x0)*4) end end
    end
    s.render_key=key;show(45,s,bounds.x,bounds.y)
end
function M.draw(id,path,x,y,w,h,angle,circle,right,exclude,clip,badge)
    local im=M.image(path);if not im then M.hide(id);return false end
    local s=surface(id,w,h);local ctx=s.g
    local key={path,tostring(x),tostring(y),tostring(w),tostring(h),tostring(angle),tostring(circle),tostring(right),tostring(badge)}
    local function bounds(b)
        if b then key[#key+1]=table.concat({b.x,b.y,b.w,b.h},',') else key[#key+1]='-' end
    end
    bounds(exclude);bounds(clip);for _,b in ipairs(obstacles or {}) do bounds(b) end
    key=table.concat(key,':')
    if s.render_key==key then
        if not visible[id] then show(id,s,x,y) elseif frame then frame[id]=true end
        return true
    end
    g.GdipResetWorldTransform(ctx);g.GdipResetClip(ctx);g.GdipGraphicsClear(ctx,0)
    if circle then
        local p=pointer();g.GdipCreatePath(0,p);g.GdipAddPathEllipse(p[0],.5,.5,s.w-1,s.h-1)
        g.GdipSetClipPath(ctx,p[0],0);g.GdipDeletePath(p[0])
    end
    if right then g.GdipSetClipRect(ctx,0,0,math.max(0,right-x),s.h,1) end
    if exclude then g.GdipSetClipRect(ctx,exclude.x-x,exclude.y-y,exclude.w,exclude.h,4) end
    for _,b in ipairs(obstacles or {}) do g.GdipSetClipRect(ctx,b.x-x,b.y-y,b.w,b.h,4) end
    if clip then g.GdipSetClipRect(ctx,clip.x-x,clip.y-y,clip.w,clip.h,1) end
    g.GdipTranslateWorldTransform(ctx,s.w/2,s.h/2,0);g.GdipRotateWorldTransform(ctx,angle or 0,0)
    local sw,sh=im.w,im.h;local sx,sy=0,0
    if circle then local side=math.min(sw,sh);sx=(sw-side)/2;sy=(sh-side)/2;sw=side;sh=side end
    g.GdipDrawImageRectRectI(ctx,im.image,-s.w/2,-s.h/2,s.w,s.h,sx,sy,sw,sh,2,nil,nil,nil)
    if badge then
        g.GdipResetWorldTransform(ctx)
        local b=pointer();g.GdipCreateSolidFill(0x90000000,b)
        local r=math.min(s.w,s.h)*.25;local cx,cy=s.w/2,s.h/2
        g.GdipFillEllipse(ctx,b[0],cx-r,cy-r,r*2,r*2);g.GdipDeleteBrush(b[0])
        g.GdipCreateSolidFill(0xffffffff,b)
        if badge=='pause' then
            g.GdipFillRectangleI(ctx,b[0],cx-r*.44,cy-r*.5,r*.27,r)
            g.GdipFillRectangleI(ctx,b[0],cx+r*.17,cy-r*.5,r*.27,r)
        else
            local path=pointer();g.GdipCreatePath(0,path)
            g.GdipAddPathLine(path[0],cx-r*.29,cy-r*.51,cx+r*.50,cy)
            g.GdipAddPathLine(path[0],cx+r*.50,cy,cx-r*.29,cy+r*.51)
            g.GdipClosePathFigure(path[0]);g.GdipFillPath(ctx,b[0],path[0]);g.GdipDeletePath(path[0])
        end
        g.GdipDeleteBrush(b[0])
    end
    s.render_key=key;show(id,s,x,y);return true
end
function M.clear()
    for id,s in pairs(surfaces) do M.hide(id);release(s) end;surfaces={}
    for _,im in pairs(images) do g.GdipDisposeImage(im.image) end;images={}
    frame=nil;obstacles=nil
end
mp.register_event('shutdown',function() M.clear();g.GdiplusShutdown(token[0]) end)
return M
