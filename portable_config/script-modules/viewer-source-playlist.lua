-- Prepare directory membership after first presentation. The core publishes the
-- completed order once and verifies the ID of the entry we started from.
local utils,ffi=require 'mp.utils',require 'ffi'
pcall(ffi.cdef,[[int MultiByteToWideChar(unsigned int,unsigned long,const char*,int,wchar_t*,int);int StrCmpLogicalW(const wchar_t*,const wchar_t*);]])
local kernel,shell=ffi.load('kernel32'),ffi.load('shlwapi')
local function wide(value)
    local n=kernel.MultiByteToWideChar(65001,0,value,-1,nil,0);local out=ffi.new('wchar_t[?]',n)
    kernel.MultiByteToWideChar(65001,0,value,-1,out,n);return out
end
local function identity(path) return path:gsub('/','\\'):lower() end
return function(source,path,view,policy,id,done)
    local dir=utils.split_path(path)
    local category=source.kind(path)
    local key=identity(path)
    local explorer=type(view)=='table' and view.source=='explorer' and type(view.files)=='table'
    if explorer then
        local found=false
        for _,file in ipairs(view.files) do if identity(file)==key then found=true;break end end
        explorer=found
    end
    local files=explorer and view.files or utils.readdir(dir,'files') or {}
    local allowed={}
    for _,v in ipairs(mp.get_property_native('options/directory-filter-types') or {}) do allowed[v]=true end
    local entries,names={},{}
    local cursor=1
    local timer
    local function step()
        local deadline=mp.get_time()+.004
        while cursor<=#files do
            local file=explorer and files[cursor] or utils.join_path(dir,files[cursor])
            local kind=source.kind(file)
            if identity(file)==key or kind and (policy=='same' and kind==category or policy=='filter' and allowed[kind]) then
                entries[#entries+1]=file
                if not explorer then names[file]=wide(files[cursor]) end
            end
            cursor=cursor+1
            if mp.get_time()>=deadline then timer=mp.add_timeout(.001,step);return end
        end
        if not explorer then
            table.sort(entries,function(a,b)
                local c=shell.StrCmpLogicalW(names[a],names[b]);return c<0 or c==0 and a<b
            end)
        end
        for i,file in ipairs(entries) do
            if identity(file)==key then
                local result=mp.command_native({'viewer-directory-list',id,i-1,entries})
                if result~=nil then
                    mp.set_property_native('user-data/viewer/source-playlist',{source=path,kind=category,count=#entries,
                        order=explorer and 'explorer' or 'natural-name'})
                end
                break
            end
        end
        done()
    end
    timer=mp.add_timeout(0,step)
    return function() if timer then timer:kill() end end
end
