-- Preserve directory discovery for adapters whose decoder input is a URL.
-- This only expands a direct singleton file, never an explicit playlist.
local utils,ffi=require 'mp.utils',require 'ffi'
pcall(ffi.cdef,[[int MultiByteToWideChar(unsigned int,unsigned long,const char*,int,wchar_t*,int);int StrCmpLogicalW(const wchar_t*,const wchar_t*);]])
local kernel,shell=ffi.load('kernel32'),ffi.load('shlwapi')
local function wide(value)
    local n=kernel.MultiByteToWideChar(65001,0,value,-1,nil,0);local out=ffi.new('wchar_t[?]',n)
    kernel.MultiByteToWideChar(65001,0,value,-1,out,n);return out
end
local function identity(path) return path:gsub('/','\\'):lower() end
return function(source,path)
    local policy=mp.get_property('options/autocreate-playlist','no')
    if policy~='same' and policy~='filter' then return end
    local list=mp.get_property_native('playlist') or {}
    if #list~=1 or list[1]['playlist-path'] or identity(source.path(list[1].filename))~=identity(path) then return end
    local dir=utils.split_path(path);local category=source.kind(path)
    if not category or path:match('^%a[%w+.-]*://') then return end
    local allowed={};for _,kind in ipairs(mp.get_property_native('options/directory-filter-types') or {}) do allowed[kind]=true end
    local entries={}
    for _,name in ipairs(utils.readdir(dir,'files') or {}) do
        local file=utils.join_path(dir,name);local kind=source.kind(file)
        if identity(file)==identity(path) or (kind and (policy=='same' and kind==category or policy=='filter' and allowed[kind])) then
            entries[#entries+1]={path=file,name=wide(name)}
        end
    end
    table.sort(entries,function(a,b) return shell.StrCmpLogicalW(a.name,b.name)<0 end)
    local index
    for i,entry in ipairs(entries) do if identity(entry.path)==identity(path) then index=i-1;break end end
    if not index or #entries<2 then return end
    for _,entry in ipairs(entries) do if identity(entry.path)~=identity(path) then mp.commandv('loadfile',entry.path,'append') end end
    if index>0 then mp.commandv('playlist-move',0,index+1) end
    mp.set_property_native('user-data/viewer/source-playlist',{source=path,kind=category,count=#entries})
end
