-- Shared contract: path identifies the original file; input is seekable media.
-- New consumers must resolve media here, never implement format-specific paths.
if _G.__viewer_media_source then return _G.__viewer_media_source end
local utils=require 'mp.utils'
local content=assert(loadfile(mp.find_config_file('script-modules/viewer-content.lua')))()
local M={}
local adapters={}
local registry=mp.find_config_file('windows/media-source-formats.conf')
local file=registry and io.open(registry,'rb')
if file then
    for line in file:lines() do
        local extension,kind,decoder,label=line:match('^%s*([%w-]+)%s*=%s*(%a+)%s*|%s*([%w_-]+)%s*|%s*(.-)%s*$')
        if extension then
            assert(kind=='audio' or kind=='video' or kind=='image','Invalid adapter category: '..kind)
            assert(label~='' and not adapters[extension:lower()],'Invalid or duplicate media adapter')
            adapters[extension:lower()]={container=label,kind=kind,decoder=decoder}
        elseif not line:match('^%s*#') and not line:match('^%s*$') then error('Invalid media adapter registry line: '..line) end
    end
    file:close()
end
_G.__viewer_media_source=M
local pending,serial={},0
function M.path(path)
    if path:match('^%a[%w+.-]*://') then return path end
    if not path:match('^%a:[/\\]') and not path:match('^[/\\]') then
        path=utils.join_path(mp.get_property('working-directory',''),path)
    end
    return path
end
function M.adapter(path)
    if path:match('^%a[%w+.-]*://') then return nil end
    local detected=content.read(M.path(path))
    if detected then return adapters[detected.format] end
    local hint=adapters[(path:match('%.([^./\\]+)$') or ''):lower()]
    -- Only a decoder hint for headerless legacy encodings; the isolated codec
    -- performs content identification/validation before producing any pixels.
    return hint and (hint.decoder=='legacy-image' or hint.decoder=='document-image' or hint.decoder=='native-image') and hint or nil
end
function M.adapted(path)
    return M.adapter(path)~=nil
end
function M.register_extensions()
    for _,kind in ipairs({'audio','video','image'}) do
        local list=mp.get_property_native('options/'..kind..'-exts') or {};local seen={}
        for _,ext in ipairs(list) do seen[ext:lower()]=true end
        local additions={};for ext,entry in pairs(adapters) do if entry.kind==kind and not seen[ext] then additions[#additions+1]=ext end end
        table.sort(additions);for _,ext in ipairs(additions) do list[#list+1]=ext end
        if #additions>0 then mp.set_property_native('options/'..kind..'-exts',list) end
    end
end
function M.kind(path)
    local detected=content.read(M.path(path));if detected then return detected.kind end
    local adapter=M.adapter(path);if adapter then return adapter.kind end
    local name=tostring(path or '')
    if name:match('^%a[%w+.-]*://') then name=name:gsub('[?#].*$','') end
    local ext=name:lower():match('%.([^./\\]+)$')
    for _,kind in ipairs({'image','video','audio'}) do
        for _,candidate in ipairs(mp.get_property_native('options/'..kind..'-exts') or {}) do if candidate:lower()==ext then return kind end end
    end
end
function M.entries() return adapters end
function M.container(path,format)
    local adapter=M.adapter(path)
    return adapter and (adapter.container..'（内部 '..format:upper()..'）') or nil
end
function M.input(path)
    path=M.path(path)
    if not M.adapted(path) then return path end
    return M.byte_input(path)
end
-- Tools such as ffprobe may force image2 from a misleading suffix. Expose a
-- seekable, extension-free byte URL for analysis, preserving ordinary playback.
function M.byte_input(path)
    path=M.path(path)
    if path:match('^%a[%w+.-]*://') then return path end
    local service=mp.get_property_native('user-data/viewer/media-source-service')
    if type(service)~='table' or not service.base then return nil end
    return service.base..path:gsub('.',function(c) return string.format('%02x',c:byte()) end)..'/media'
end
function M.prepare(path,callback)
    path=M.path(path)
    local input=M.byte_input(path)
    if input then callback(input);return end
    serial=serial+1;local id=tostring(serial)
    local timer=mp.add_timeout(8,function()
        local p=pending[id];pending[id]=nil
        if p then p.callback(nil,'Media source startup timed out') end
    end)
    pending[id]={callback=callback,timer=timer}
    mp.commandv('script-message-to','viewer_media_source','resolve',mp.get_script_name(),id,path)
end
mp.register_script_message('media-source-result',function(id,input,err)
    local p=pending[id];if not p then return end
    pending[id]=nil;p.timer:kill();p.callback(input~='' and input or nil,err)
end)
mp.register_event('shutdown',function()
    for _,p in pairs(pending) do p.timer:kill() end
    pending={}
end)
return M
