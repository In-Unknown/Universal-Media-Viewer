-- One directory by default; optional fixed-root, files-first depth-first list.
local utils=require 'mp.utils'
local source=assert(loadfile(mp.find_config_file('script-modules/viewer-media-source.lua')))()
local discover=assert(loadfile(mp.find_config_file('script-modules/viewer-source-playlist.lua')))()
local helper=mp.find_config_file('windows/explorer-order.exe')
local busy=false
local stop_discovery
local scan,flat_root,flat_scope
local generation=0
local directory_policy=mp.get_property('options/autocreate-playlist','same')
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
    if busy or scan then return end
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
            local inside=file and (flat_root and file:sub(1,#flat_root+1)==flat_root..'/' or
                not flat_root and file:match('^(.*)/[^/]+$')==dir)
            if not inside or (stat and stat.is_dir) then mp.commandv('playlist-remove',i-1) end
        end
    end
    mp.set_property('user-data/viewer/playlist-directory',flat_root or dir)
    busy=false
end
mp.register_event('file-loaded',prune)
mp.observe_property('playlist','native',prune)

local function cancel_scan(message)
    local old=scan;scan=nil
    if old then
        mp.commandv('script-message-to','viewer_feedback','operation-end','folder-scan',message or '已取消文件列表展平')
        if old.job then mp.abort_async_command(old.job) end
        if old.timer then old.timer:kill() end
        if old.deadline then old.deadline:kill() end
    end
    mp.set_property_native('user-data/viewer/flatten-folders',flat_root~=nil)
    mp.set_property_native('user-data/viewer/flatten-scope',flat_scope or '')
    mp.set_property_native('user-data/viewer/playlist-scanning',false)
end
mp.register_script_message('toggle-flatten',function(scope)
    if busy then return end
    if scope~=nil and scope~='' and scope~='current' and scope~='parent' then return end
    local active=mp.get_property_native('user-data/viewer/flatten-folders',false)
    local selected=mp.get_property_native('user-data/viewer/flatten-scope','current')
    stop_discovery()
    local enable=not active or (scope~=nil and scope~='' and scope~=selected)
    scope=(scope=='parent') and 'parent' or 'current'
    cancel_scan()
    local path=source.path(mp.get_property('path',''))
    local stat=not path:match('^%a[%w+.-]*://') and utils.file_info(path)
    if not helper or not stat or not stat.is_file then
        mp.commandv('script-message-to','viewer_feedback','toast','此功能需要正在打开的本地媒体文件');return
    end
    local task={path=path,enable=enable,root=normalized(utils.split_path(path)),entries={}}
    scan=task
    mp.set_property_native('user-data/viewer/flatten-folders',enable)
    mp.set_property_native('user-data/viewer/flatten-scope',enable and scope or '')
    mp.set_property_native('user-data/viewer/playlist-scanning',true)
    mp.commandv('script-message-to','viewer_feedback','operation-start','folder-scan','正在读取文件夹并建立播放列表…','0')
    local function fail(message)
        if scan~=task then return end
        cancel_scan(message)
    end
    task.deadline=mp.add_timeout(120,function() fail('目录读取超时，保留原播放列表') end)
    task.job=mp.command_native_async({name='subprocess',playback_only=false,capture_stdout=true,capture_stderr=true,
        args={helper,enable and (scope=='parent' and '--tree-parent' or '--tree') or '--folder',path}},function(ok,result)
        if scan~=task then return end
        task.job=nil
        local data=ok and result and result.status==0 and utils.parse_json(result.stdout or '')
        if not data or type(data.files)~='table' then fail('无法读取目录，保留原播放列表');return end
        if data.root then task.root=normalized(data.root) end
        local kind=source.kind(path)
        local policy=directory_policy
        local allowed={};for _,v in ipairs(mp.get_property_native('options/directory-filter-types',{})) do allowed[v]=true end
        local index,cursor,seen=nil,1,{}
        local function step()
            if scan~=task then return end
            if normalized(mp.get_property('path'))~=normalized(path) then cancel_scan();return end
            -- Content sniffing is bounded per tick; enumeration itself runs in
            -- the helper, so a large tree never blocks playback's script loop.
            local until_time=mp.get_time()+.008
            repeat
                local file=data.files[cursor];if not file then break end
                local key=normalized(file);local category=source.kind(file)
                if not seen[key] and (key==normalized(path) or category and
                    (policy=='filter' and allowed[category] or policy~='filter' and category==kind)) then
                    seen[key]=true;task.entries[#task.entries+1]=file
                    if key==normalized(path) then index=#task.entries end
                end
                cursor=cursor+1
            until mp.get_time()>=until_time
            if cursor<=#data.files then task.timer=mp.add_timeout(.001,step);return end
            if not index then fail('当前文件已不在目录中，保留原播放列表');return end
            task.deadline:kill()
            busy=true
            mp.set_property_native('user-data/viewer/playlist-rebuilding',true)
            -- Keep the current playlist entry/decoder alive: no replace load,
            -- seek, pause change or playlist-pos write is permitted here.
            mp.commandv('playlist-unshuffle')
            mp.commandv('playlist-clear')
            local function finish_rebuild()
            scan=nil
            if index>1 then mp.commandv('playlist-move',0,index) end
            flat_root=enable and task.root or nil
            flat_scope=enable and scope or nil
            mp.set_property_native('user-data/viewer/flatten-root',flat_root or '')
            mp.set_property('user-data/viewer/playlist-directory',flat_root or task.root)
            mp.set_property_native('user-data/viewer/source-playlist',{source=path,kind=kind,count=#task.entries,
                order=data.explorer_views>0 and 'explorer-depth-first' or 'natural-name-depth-first',recursive=enable,root=task.root})
            busy=false
            mp.set_property_native('user-data/viewer/playlist-scanning',false)
            mp.set_property_native('user-data/viewer/playlist-rebuilding',false)
            generation=generation+1
            mp.set_property_number('user-data/viewer/playlist-generation',generation)
            local message=enable and '已展平嵌套文件夹' or '已恢复当前文件夹'
            if (data.skipped or 0)>0 then message=message..'（跳过不可访问目录或目录链接）' end
            mp.commandv('script-message-to','viewer_feedback','operation-end','folder-scan',message)
            end
            local append_index=1
            local function append_chunk()
                local deadline=mp.get_time()+.004
                repeat
                    local i=append_index
                    if i>#task.entries then finish_rebuild();return end
                    if i~=index then mp.commandv('loadfile',task.entries[i],'append') end
                    append_index=i+1
                until mp.get_time()>=deadline
                task.timer=mp.add_timeout(.001,append_chunk)
            end
            append_chunk()
        end
        step()
    end)
end)

-- Only the playlist owner expands the original filename. Let the native VO
-- present first; directory size and Explorer response time cannot gate decoding.
local pending,start_scan
stop_discovery=function()
    start_scan=nil
    if pending then pending();pending=nil end
    mp.set_property_native('user-data/viewer/playlist-discovery-pending',false)
end
mp.add_hook('on_load',7,function()
    stop_discovery()
    if scan and not busy then cancel_scan() end
    local path=source.path(mp.get_property('path',''))
    local opening=normalized(path)
    if flat_root and (not opening or opening:sub(1,#flat_root+1)~=flat_root..'/') then
        flat_root=nil;flat_scope=nil
        mp.set_property_native('user-data/viewer/flatten-scope','')
        mp.set_property_native('user-data/viewer/flatten-root','')
        mp.set_property_native('user-data/viewer/flatten-folders',false)
    end
    if flat_root or not opening or mp.get_property_number('playlist-count')~=1 then return end
    local policy=mp.get_property('options/autocreate-playlist','no')
    if policy~='same' and policy~='filter' then return end
    directory_policy=policy
    local entry=mp.get_property_native('playlist/0') or {}
    if not entry.id or entry['playlist-path'] or not source.kind(path) then return end
    mp.set_property('file-local-options/autocreate-playlist','no')
    mp.set_property_native('user-data/viewer/playlist-discovery-pending',true)
    start_scan=function()
        local job,timer,cancel_work
        local live=true
        pending=function()
            live=false
            if job then mp.abort_async_command(job) end
            if timer then timer:kill() end
            if cancel_work then cancel_work() end
        end
        local function begin(view)
            if not live or cancel_work then return end
            if timer then timer:kill();timer=nil end
            cancel_work=discover(source,path,view,policy,entry.id,function()
                pending=nil
                mp.set_property_native('user-data/viewer/playlist-discovery-pending',false)
            end)
        end
        if not helper then begin();return end
        timer=mp.add_timeout(.5,function() if job then mp.abort_async_command(job) end;begin() end)
        job=mp.command_native_async({name='subprocess',playback_only=false,capture_stdout=true,capture_stderr=true,
            args={helper,path}},function(ok,result)
            job=nil
            begin(ok and result and result.status==0 and utils.parse_json(result.stdout or '') or nil)
        end)
    end
end)
mp.register_event('playback-restart',function()
    local run=start_scan;start_scan=nil
    if run then run() end
end)
mp.register_event('shutdown',function() cancel_scan();stop_discovery() end)
