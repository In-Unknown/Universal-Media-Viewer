-- Shared project-local storage. Missing write access is an error, never a
-- reason to silently scatter private player files into the user's profile.
local ffi,utils=require 'ffi',require 'mp.utils'
pcall(ffi.cdef,[[
int MultiByteToWideChar(unsigned int,unsigned long,const char*,int,wchar_t*,int);
int CreateDirectoryW(const wchar_t*,void*);
unsigned long GetLastError(void);
]])
local kernel=ffi.load('kernel32')
local config=assert(mp.find_config_file('mpv.conf'),'mpv.conf is required for portable storage')
local dir=utils.split_path(config)
local cache=utils.join_path(dir,'cache')
local function mkdir(path)
    local n=kernel.MultiByteToWideChar(65001,0,path,-1,nil,0)
    assert(n>0,'Invalid portable cache path')
    local wide=ffi.new('wchar_t[?]',n);kernel.MultiByteToWideChar(65001,0,path,-1,wide,n)
    assert(kernel.CreateDirectoryW(wide,nil)~=0 or kernel.GetLastError()==183,'Cannot create portable cache: '..path)
end
mkdir(cache)
local runtime=utils.join_path(cache,'runtime');mkdir(runtime)
return {cache=cache,runtime=runtime,file=function(name) return utils.join_path(runtime,name) end}
