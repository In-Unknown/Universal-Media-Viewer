-- Navigation is scoped to the directory of the current local file. Never
-- enumerate descendants, follow directory playlist entries, or retain entries
-- from other directories when a list is expanded by mpv.
local utils=require 'mp.utils'
local busy=false
local function normalized(path)
    if not path or path:match('^%a[%w+.-]*://') then return nil end
    if not path:match('^%a:[/\\]') and not path:match('^[/\\]') then path=utils.join_path(mp.get_property('working-directory',''),path) end
    path=path:gsub('\\','/'):lower()
    local parts={}
    for part in path:gmatch('[^/]+') do
        if part=='..' then table.remove(parts) elseif part~='.' then parts[#parts+1]=part end
    end
    return (path:sub(1,2)=='//' and '//' or '')..table.concat(parts,'/')
end
local function prune()
    if busy then return end
    local current=normalized(mp.get_property('path'))
    local dir=current and current:match('^(.*)/[^/]+$')
    if not dir then return end
    busy=true
    local list=mp.get_property_native('playlist') or {}
    for i=#list,1,-1 do
        local item=list[i]
        local file=normalized(item.filename)
        if not item.current then
            local stat=file and utils.file_info(item.filename)
            if not file or file:match('^(.*)/[^/]+$')~=dir or (stat and stat.is_dir) then mp.commandv('playlist-remove',i-1) end
        end
    end
    mp.set_property('user-data/viewer/playlist-directory',dir)
    busy=false
end
mp.register_event('file-loaded',prune)
mp.observe_property('playlist','native',prune)
