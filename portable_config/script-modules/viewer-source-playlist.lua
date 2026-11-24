-- Shared discovery/order for native media and adapted decoder inputs alike.
-- Only expand a direct singleton file, never an explicit playlist.
local utils,ffi=require 'mp.utils',require 'ffi'
pcall(ffi.cdef,[[int MultiByteToWideChar(unsigned int,unsigned long,const char*,int,wchar_t*,int);int StrCmpLogicalW(const wchar_t*,const wchar_t*);]])
local kernel,shell=ffi.load('kernel32'),ffi.load('shlwapi')
local function wide(value)
    local n=kernel.MultiByteToWideChar(65001,0,value,-1,nil,0);local out=ffi.new('wchar_t[?]',n)
    kernel.MultiByteToWideChar(65001,0,value,-1,out,n);return out
end
local function identity(path) return path:gsub('/','\\'):lower() end
return function(source,path,view,policy)
    if mp.get_property_native('user-data/viewer/flatten-folders',false) then return end
    if not policy and mp.get_property_native('user-data/viewer/playlist-discovery-pending',false) then return end
    policy=policy or mp.get_property('options/autocreate-playlist','no')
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
    table.sort(entries,function(a,b)
        local comparison=shell.StrCmpLogicalW(a.name,b.name)
        return comparison~=0 and comparison<0 or (comparison==0 and a.path<b.path)
    end)
    local ordering='natural-name'
    if type(view)=='table' and view.source=='explorer' and type(view.files)=='table' then
        local by_path,ordered,found={},{},false
        for _,entry in ipairs(entries) do by_path[identity(entry.path)]=entry end
        for _,file in ipairs(view.files) do
            if type(file)=='string' then
                local key=identity(file);local entry=by_path[key]
                if entry then
                    ordered[#ordered+1]=entry;by_path[key]=nil
                    if key==identity(path) then found=true end
                end
            end
        end
        -- A matching view defines both membership and order, including filters.
        -- A stale/mismatched view must never remove the file being opened.
        if found then entries=ordered;ordering='explorer' end
    end
    local index
    for i,entry in ipairs(entries) do if identity(entry.path)==identity(path) then index=i-1;break end end
    if not index then return end
    for _,entry in ipairs(entries) do if identity(entry.path)~=identity(path) then mp.commandv('loadfile',entry.path,'append') end end
    if index>0 then mp.commandv('playlist-move',0,index+1) end
    mp.set_property_native('user-data/viewer/source-playlist',{source=path,kind=category,count=#entries,order=ordering})
    return true
end
