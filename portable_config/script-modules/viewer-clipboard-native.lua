local ffi=require 'ffi'
ffi.cdef[[
void * __stdcall GlobalAlloc(unsigned int,size_t);
void * __stdcall GlobalLock(void *);
int __stdcall GlobalUnlock(void *);
void * __stdcall GlobalFree(void *);
int __stdcall OpenClipboard(void *);
int __stdcall EmptyClipboard(void);
int __stdcall CloseClipboard(void);
void * __stdcall SetClipboardData(unsigned int,void *);
unsigned int __stdcall RegisterClipboardFormatW(const wchar_t *);
int __stdcall MultiByteToWideChar(unsigned int,unsigned long,const char *,int,wchar_t *,int);
typedef struct { unsigned long offset;long x,y;int nonclient,wide; } CLIP_DROP;
typedef struct { unsigned long size;long w,h;unsigned short planes,bits;
 unsigned long compression,bytes;long xppm,yppm;unsigned long used,important; } CLIP_DIB;
]]
local u,k=ffi.load('user32'),ffi.load('kernel32')
local M={}
local function wide(text)
    local n=k.MultiByteToWideChar(65001,0,text,#text,nil,0)
    local buffer=ffi.new('wchar_t[?]',n+2)
    k.MultiByteToWideChar(65001,0,text,#text,buffer,n)
    return buffer,n
end
local function format(name) local w=wide(name);return u.RegisterClipboardFormatW(w) end
local function write(owner,formats)
    local blocks={}
    local function free() for _,b in ipairs(blocks) do if b.memory then k.GlobalFree(b.memory) end end end
    for _,item in ipairs(formats) do
        local memory=k.GlobalAlloc(2,#item.data)
        if memory==nil then free();return false,'内存不足' end
        blocks[#blocks+1]={id=item.id,memory=memory}
        local ptr=k.GlobalLock(memory)
        if ptr==nil then free();return false,'无法访问剪贴板内存' end
        ffi.copy(ptr,item.data,#item.data);k.GlobalUnlock(memory)
    end
    if u.OpenClipboard(owner)==0 then free();return false,'剪贴板正被占用' end
    local success=u.EmptyClipboard()~=0
    if success then
        for _,b in ipairs(blocks) do
            if u.SetClipboardData(b.id,b.memory)~=nil then b.memory=nil else success=false;break end
        end
    end
    u.CloseClipboard();free()
    return success,success and nil or '无法写入剪贴板'
end
function M.file(owner,path)
    local header=ffi.new('CLIP_DROP');header.offset=ffi.sizeof(header);header.wide=1
    local value,n=wide(path)
    local effect=ffi.new('unsigned long[1]',1) -- DROPEFFECT_COPY
    return write(owner,{{id=15,data=ffi.string(header,ffi.sizeof(header))..ffi.string(value,(n+2)*2)},
        {id=format('Preferred DropEffect'),data=ffi.string(effect,4)}})
end
function M.image(owner,frame,png)
    if frame.format~='bgr0' or frame.w<=0 or frame.h<=0 or frame.stride<frame.w*4 or #frame.data<frame.stride*frame.h then return false,'无法读取图片像素' end
    local h=ffi.new('CLIP_DIB');h.size=40;h.w=frame.w;h.h=-frame.h;h.planes=1;h.bits=32;h.bytes=frame.w*frame.h*4
    local rows={ffi.string(h,40)}
    for y=0,frame.h-1 do rows[#rows+1]=frame.data:sub(y*frame.stride+1,y*frame.stride+frame.w*4) end
    local formats={{id=8,data=table.concat(rows)}} -- CF_DIB: actual pixels, not a filename.
    if png then formats[#formats+1]={id=format('PNG'),data=png} end
    return write(owner,formats)
end
return M
