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
int __stdcall GdipCreateImageAttributes(void **);
int __stdcall GdipSetImageAttributesWrapMode(void *,int,unsigned int,int);
int __stdcall GdipDisposeImageAttributes(void *);
int __stdcall GdipSaveGraphics(void *,unsigned int *);
int __stdcall GdipRestoreGraphics(void *,unsigned int);
int __stdcall GdipResetWorldTransform(void *);
int __stdcall GdipTranslateWorldTransform(void *,float,float,int);
int __stdcall GdipRotateWorldTransform(void *,float,int);
int __stdcall GdipDrawImageRectRectI(void *,void *,int,int,int,int,int,int,int,int,int,void *,void *,void *);
int __stdcall GdipDrawImageRectRect(void *,void *,float,float,float,float,float,float,float,float,int,void *,void *,void *);
int __stdcall GdipCreatePath(int,void **);
int __stdcall GdipAddPathArc(void *,float,float,float,float,float,float);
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
local spectrum_labels=assert(loadfile(mp.find_config_file('script-modules/viewer-spectrum-labels.lua')))()
local spectrum_sampling=assert(loadfile(mp.find_config_file('script-modules/viewer-spectrum-sampling.lua')))()
local frame,obstacles,commands,atlas
function M.begin_frame(blocks) frame={};obstacles=blocks;commands={} end
function M.end_frame()
    for id in pairs(visible) do if not frame[id] then M.hide(id) end end
    -- Submit all bitmap moves in one synchronous command. Waiting separately
    -- for every thumbnail serializes the script against the playback thread.
    if commands and #commands>0 then mp.command(table.concat(commands,';')) end
    commands=nil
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
    if atlas and id>=51 and id<80 then
        atlas.items[#atlas.items+1]={surface=s,x=x-atlas.x,y=y-atlas.y}
        M.hide(id);return
    end
    local address=string.format('%.0f',tonumber(ffi.cast('uintptr_t',s.bytes)))
    if commands then
        commands[#commands+1]=string.format('overlay-add %d %d %d &%s 0 bgra %d %d %d',id,math.floor(x),math.floor(y),address,s.w,s.h,s.w*4)
    else mp.commandv('overlay-add',id,math.floor(x),math.floor(y),'&'..address,0,'bgra',s.w,s.h,s.w*4) end
    visible[id]=true;if frame then frame[id]=true end
    M.stats.uploads[tostring(id)]=(M.stats.uploads[tostring(id)] or 0)+1
end
function M.hide(id)
    if visible[id] then
        if commands then commands[#commands+1]='overlay-remove '..id else mp.commandv('overlay-remove',id) end
        visible[id]=nil;M.stats.removals[tostring(id)]=(M.stats.removals[tostring(id)] or 0)+1
    end
end
function M.retain(id) if frame and visible[id] then frame[id]=true end end
function M.begin_playlist(x,y,w,h)
    atlas={x=math.floor(x),y=math.floor(y),w=math.ceil(w),h=math.ceil(h),items={}}
end
function M.end_playlist()
    local group=atlas;atlas=nil;if not group then return end
    local s=surface(49,group.w,group.h);local keys={}
    for _,item in ipairs(group.items) do
        keys[#keys+1]=item.surface.render_key or ''
        keys[#keys+1]=string.format('%.3f,%.3f',item.x,item.y)
    end
    local key=table.concat(keys,'|')
    if s.render_key~=key then
        g.GdipResetWorldTransform(s.g);g.GdipResetClip(s.g);g.GdipGraphicsClear(s.g,0)
        for _,item in ipairs(group.items) do
            local p=item.surface
            g.GdipDrawImageRectRectI(s.g,p.bitmap,item.x,item.y,p.w,p.h,0,0,p.w,p.h,2,nil,nil,nil)
        end
        s.render_key=key
    end
    show(49,s,group.x,group.y)
end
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
    local im=images[path];if im then
        if im.rotation_source then g.GdipDisposeImage(im.rotation_source) end
        g.GdipDisposeImage(im.image);images[path]=nil
    end
end
local function rotation_source(im,w,h)
    if im.rotation_source and im.rotation_w==w and im.rotation_h==h then return im.rotation_source end
    if im.rotation_source then g.GdipDisposeImage(im.rotation_source);im.rotation_source=nil end
    local bitmap,ctx=pointer(),pointer()
    if g.GdipCreateBitmapFromScan0(w,h,0,0xE200B,nil,bitmap)~=0 then return nil end
    if g.GdipGetImageGraphicsContext(bitmap[0],ctx)~=0 then g.GdipDisposeImage(bitmap[0]);return nil end
    g.GdipSetInterpolationMode(ctx[0],7);g.GdipSetPixelOffsetMode(ctx[0],4)
    local side=math.min(im.w,im.h)
    g.GdipDrawImageRectRectI(ctx[0],im.image,0,0,w,h,(im.w-side)/2,(im.h-side)/2,side,side,2,nil,nil,nil)
    g.GdipDeleteGraphics(ctx[0]);im.rotation_source=bitmap[0];im.rotation_w=w;im.rotation_h=h
    return bitmap[0]
end
local function spectrum_content(tiles,s,left,step,revision,rate)
    local key=table.concat({left,step,revision,rate},':')
    if s.render_key==key then return end
    local ctx=s.g
    g.GdipResetWorldTransform(ctx);g.GdipResetClip(ctx);g.GdipGraphicsClear(ctx,0xff000000)
    local right=left+s.w*step
    -- Both audio and video use this complete two-track composition.
    local sh=math.floor((s.h-4)*.56)
    local level_top=sh+4;local lh=s.h-level_top
    local segments=spectrum_sampling.segments(tiles,left,right)
    local signal={};local levels=spectrum_sampling.levels(segments,left,step,s.w)
    -- Filter spatial minification and retain fractional motion. Nearest-neighbor
    -- selection of a high-resolution cache makes unrelated bins flash on scroll.
    g.GdipSetInterpolationMode(ctx,7)
    local attributes=pointer();g.GdipCreateImageAttributes(attributes)
    g.GdipSetImageAttributesWrapMode(attributes[0],3,0,0) -- mirror edge texels, no black seams
    for _,part in ipairs(segments) do
        local tile=part.tile
        local im=M.image(tile.path)
        local first=math.max(0,math.ceil((part.start-left)/step-.5))
        local last=math.min(s.w,math.ceil((part.finish-left)/step-.5))
        if im and last>first then
            local state=ffi.new('unsigned int[1]');g.GdipSaveGraphics(ctx,state)
            g.GdipSetClipRect(ctx,first,0,last-first,sh,1)
            local dx=(tile.start-left)/step;local dw=tile.duration/step
            g.GdipDrawImageRectRect(ctx,im.image,dx,0,dw,sh,0,0,im.w,im.h,2,attributes[0],nil,nil)
            g.GdipRestoreGraphics(ctx,state[0])
        end
    end
    g.GdipDisposeImageAttributes(attributes[0])
    -- A finite display floor of -90 dBFS maps silence to the top.
    for xx=0,s.w-1 do
        local db=levels[xx] or -math.huge;signal[xx]=db>-math.huge
        local height=math.floor(lh*math.max(0,math.min(1,(db+90)/90))+.5)
        for yy=0,height-1 do
            local v=yy/math.max(1,lh-1)
            local at=((level_top+yy)*s.w+xx)*4
            s.bytes[at]=math.floor(224-76*v+.5);s.bytes[at+1]=math.floor(84+149*v+.5);s.bytes[at+2]=math.floor(226+26*v+.5);s.bytes[at+3]=255
        end
    end
    s.signal=signal;s.render_key=key
end
function M.spectrum(tiles,position,bounds,revision,span,rate)
    span=span or 15
    rate=rate or 48000
    local s=surface(45,bounds.w,bounds.h);local ctx=s.g
    local key=table.concat({bounds.x,bounds.y,bounds.w,bounds.h,position,revision,span,rate,bounds.s or 1},':')
    for _,b in ipairs(obstacles or {}) do key=key..':'..table.concat({b.x,b.y,b.w,b.h},',') end
    if s.render_key==key then
        if not visible[45] then show(45,s,bounds.x,bounds.y) elseif frame then frame[45]=true end
        return
    end
    -- Anchor both plots to a file-origin raster. Fractional playback motion only
    -- translates already rasterized columns; it never recomputes RMS/log/height
    -- or a cubic filter at a new phase, which made shapes breathe every frame.
    local step=2*span/s.w
    local origin=(position-span)/step
    local column=math.floor(origin);local fraction=origin-column
    local content=surface('spectrum-content',s.w+1,s.h)
    spectrum_content(tiles,content,column*step,step,revision,rate)
    for yy=0,s.h-1 do
        local src=yy*content.w*4;local dst=yy*s.w*4
        for xx=0,s.w-1 do
            local from=src+xx*4;local to=dst+xx*4
            for c=0,2 do s.bytes[to+c]=math.floor(content.bytes[from+c]*(1-fraction)+content.bytes[from+4+c]*fraction+.5) end
            s.bytes[to+3]=255
        end
    end
    g.GdipResetWorldTransform(ctx);g.GdipResetClip(ctx)
    local sh=math.floor((s.h-4)*.56);local level_top=sh+4
    -- One coordinate system keeps the broad hatch continuous across both plots.
    -- This also covers silence, missing decoded data and times outside the file.
    local scale=bounds.s or 1;local pitch,band=32*scale,14*scale
    for yy=0,s.h-1 do for xx=0,s.w-1 do
        local missing=(content.signal[xx] and 0 or 1)*(1-fraction)+(content.signal[xx+1] and 0 or 1)*fraction
        if missing>0 and (xx+yy)%pitch<band then
            local at=(yy*s.w+xx)*4
            for c=0,2 do s.bytes[at+c]=math.floor(s.bytes[at+c]*(1-.18*missing)+180*.18*missing+.5) end
            s.bytes[at+3]=255
        end
    end end
    local b=pointer();g.GdipCreateSolidFill(0xffeeeeee,b)
    local marker=math.max(3,math.floor(3*(bounds.s or 1)+.5))
    g.GdipFillRectangleI(ctx,b[0],math.floor((s.w-marker)/2),0,marker,s.h);g.GdipDeleteBrush(b[0])
    local mask=surface('spectrum-label-mask',s.w,s.h)
    for _,p in ipairs(spectrum_labels.pixels(mask,scale,sh,level_top,span,rate)) do
        local at,a=p[1],p[2]
        local blue,green,red=tonumber(s.bytes[at]),tonumber(s.bytes[at+1]),tonumber(s.bytes[at+2])
        local ink=spectrum_labels.ink(red,green,blue)
        for c=0,2 do s.bytes[at+c]=math.floor(s.bytes[at+c]*(1-a)+ink*a+.5) end
    end
    -- Native bitmaps are above ASS; clear menu cutouts rather than painting black.
    for _,b in ipairs(obstacles or {}) do
        local x0,x1=math.max(0,math.floor(b.x-bounds.x)),math.min(s.w,math.ceil(b.x+b.w-bounds.x))
        local y0,y1=math.max(0,math.floor(b.y-bounds.y)),math.min(s.h,math.ceil(b.y+b.h-bounds.y))
        if x1>x0 then for y=y0,y1-1 do ffi.fill(s.bytes+(y*s.w+x0)*4,(x1-x0)*4) end end
    end
    s.render_key=key;show(45,s,bounds.x,bounds.y)
end
local function exclude_round(ctx,b,x,y)
    local r=9*(b.s or 1);local p=pointer();g.GdipCreatePath(0,p)
    for _,arc in ipairs({{b.x,b.y,180},{b.x+b.w-2*r,b.y,270},{b.x+b.w-2*r,b.y+b.h-2*r,0},{b.x,b.y+b.h-2*r,90}}) do
        g.GdipAddPathArc(p[0],arc[1]-x,arc[2]-y,r*2,r*2,arc[3],90)
    end
    g.GdipClosePathFigure(p[0]);g.GdipSetClipPath(ctx,p[0],4);g.GdipDeletePath(p[0])
end
function M.draw(id,path,x,y,w,h,angle,circle,right,exclude,clip,badge)
    local im=M.image(path);if not im then M.hide(id);return false end
    local s=surface(id,w,h);local ctx=s.g
    -- Translation does not change pixels. Cache clips in local coordinates so
    -- drawer thumbnails can move without resampling their source every frame.
    local key={path,tostring(w),tostring(h),tostring(angle),tostring(circle),tostring(badge)}
    local right_clip=right and math.max(0,math.min(s.w,right-x)) or s.w
    key[#key+1]=string.format('%.3f',right_clip)
    local function bounds(b)
        if b then
            local l,t=math.max(0,b.x-x),math.max(0,b.y-y)
            local r,d=math.min(s.w,b.x+b.w-x),math.min(s.h,b.y+b.h-y)
            key[#key+1]=r>l and d>t and string.format('%.3f,%.3f,%.3f,%.3f,%.3f',l,t,r,d,b.s or 0) or 'outside'
        else key[#key+1]='-' end
    end
    bounds(exclude);bounds(clip);for _,b in ipairs(obstacles or {}) do bounds(b) end
    key=table.concat(key,':')
    if s.render_key==key then
        if atlas and id>=51 and id<80 or not visible[id] or s.screen_x~=math.floor(x) or s.screen_y~=math.floor(y) then
            show(id,s,x,y);s.screen_x=math.floor(x);s.screen_y=math.floor(y)
        elseif frame then frame[id]=true end
        return true
    end
    g.GdipResetWorldTransform(ctx);g.GdipResetClip(ctx);g.GdipGraphicsClear(ctx,0)
    if circle then
        local p=pointer();g.GdipCreatePath(0,p);g.GdipAddPathEllipse(p[0],.5,.5,s.w-1,s.h-1)
        g.GdipSetClipPath(ctx,p[0],0);g.GdipDeletePath(p[0])
    end
    if right then g.GdipSetClipRect(ctx,0,0,math.max(0,right-x),s.h,1) end
    if exclude then g.GdipSetClipRect(ctx,exclude.x-x,exclude.y-y,exclude.w,exclude.h,4) end
    for _,b in ipairs(obstacles or {}) do exclude_round(ctx,b,x,y) end
    if clip then g.GdipSetClipRect(ctx,clip.x-x,clip.y-y,clip.w,clip.h,1) end
    g.GdipTranslateWorldTransform(ctx,s.w/2,s.h/2,0);g.GdipRotateWorldTransform(ctx,angle or 0,0)
    local sw,sh=im.w,im.h;local sx,sy=0,0
    if circle then local side=math.min(sw,sh);sx=(sw-side)/2;sy=(sh-side)/2;sw=side;sh=side end
    local source=im.image
    if circle then
        local prepared=rotation_source(im,s.w,s.h)
        if prepared then source=prepared;sx=0;sy=0;sw=s.w;sh=s.h end
    end
    g.GdipDrawImageRectRectI(ctx,source,-s.w/2,-s.h/2,s.w,s.h,sx,sy,sw,sh,2,nil,nil,nil)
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
    s.render_key=key;show(id,s,x,y);s.screen_x=math.floor(x);s.screen_y=math.floor(y);return true
end
function M.clear()
    for id,s in pairs(surfaces) do M.hide(id);release(s) end;surfaces={}
    for _,im in pairs(images) do
        if im.rotation_source then g.GdipDisposeImage(im.rotation_source) end
        g.GdipDisposeImage(im.image)
    end;images={}
    frame=nil;obstacles=nil
end
mp.register_event('shutdown',function() M.clear();g.GdiplusShutdown(token[0]) end)
return M
