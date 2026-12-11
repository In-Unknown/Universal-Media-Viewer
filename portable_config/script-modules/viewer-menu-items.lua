-- Mode-specific menu actions. Rendering/navigation stays in viewer-menu.lua.
local utils=require 'mp.utils'
local paths=assert(loadfile(mp.find_config_file('script-modules/viewer-paths.lua')))()
local function cmd(...) local c={...};return function() mp.commandv(unpack(c)) end end
local function action(text,fn,hint,checked) return {text=text,fn=fn,hint=hint,checked=checked} end
local function command(text,...) return action(text,cmd('no-osd',...)) end
local function submenu(text,children) return {text=text,children=children} end
local function bool(name) return mp.get_property_native(name,false) end
local function toggle(text,name) return action(text,cmd('no-osd','cycle',name),nil,bool(name)) end
local function flatten()
    return submenu('展平文件列表',function()
        local enabled=bool('user-data/viewer/flatten-folders')
        local scope=mp.get_property_native('user-data/viewer/flatten-scope','current')
        return {
            action('从当前展平',cmd('script-message-to','viewer_playlist','toggle-flatten','current'),nil,enabled and scope=='current'),
            action('从父目录展平',cmd('script-message-to','viewer_playlist','toggle-flatten','parent'),nil,enabled and scope=='parent'),
        }
    end)
end
local function helper(mode)
    mp.set_property_native('user-data/viewer/native-dialog-open',true)
    local resultpath=paths.file(string.format('mpv-open-%d-%d.json',mp.get_property_number('pid'),mp.get_time()*1000000))
    mp.command_native_async({name='subprocess',playback_only=false,capture_stdout=true,capture_stderr=true,
        args={mp.find_config_file('script-modules/viewer-dialog.exe'),mode,tostring(mp.get_property_number('pid')),resultpath}},function(ok,r)
        local f=io.open(resultpath,'rb');local raw=f and f:read('*a');if f then f:close() end;os.remove(resultpath)
        local data=raw and utils.parse_json(raw)
        mp.set_property_native('user-data/viewer/native-dialog-open',false)
        if data and data.status=='opened' then
            if mode=='subtitle' then mp.commandv('sub-add',data.path) else mp.commandv('loadfile',data.path,'replace') end
        elseif not data or data.status~='cancelled' then mp.commandv('script-message-to','viewer_feedback','toast','无法打开文件') end
    end)
end
local function tracks(kind)
    local entries={action('自动选择',cmd('set',kind=='audio' and 'aid' or kind=='video' and 'vid' or 'sid','auto'))}
    local prop=kind=='audio' and 'aid' or kind=='video' and 'vid' or 'sid'
    entries[#entries+1]=action('关闭',cmd('set',prop,'no'),nil,mp.get_property(prop)=='no')
    for _,t in ipairs(mp.get_property_native('track-list') or {}) do
        if t.type==kind then
            local track=t
            local name=(t.title or t.lang or ('轨道 '..t.id))..(t.codec and ' · '..t.codec or '')
            entries[#entries+1]=action(name,function() mp.set_property_number(prop,track.id) end,nil,t.selected)
        end
    end
    return entries
end
local function chapters()
    local entries={}
    for i,c in ipairs(mp.get_property_native('chapter-list') or {}) do
        local index=i-1
        entries[#entries+1]=action(c.title or ('章节 '..i),function() mp.set_property_number('chapter',index) end,nil,mp.get_property_number('chapter')==index)
    end
    return entries
end
local function update_action()
    local value=mp.get_property_native('user-data/viewer/update',{})
    return action(value.status=='available' and ('更新到 '..value.latest_version) or '检查更新',
        cmd('script-message-to','viewer_update',value.status=='available' and 'install' or 'check'))
end
local function root()
    local photo=bool('user-data/viewer/is-image')
    if mp.get_property_native('user-data/viewer/mode')=='audio' then return {
        action(bool('pause') and '播放' or '暂停',cmd('no-osd','cycle','pause'),'空格'),
        action('上一首',cmd('script-message-to','viewer_audio','previous')),
        action('下一首',cmd('script-message-to','viewer_audio','next')),
        action('播放列表 / 搜索',cmd('script-message-to','viewer_audio','toggle-playlist'),'Ctrl+F'),
        flatten(),
        action('均衡器',cmd('script-message-to','viewer_audio','equalizer')),
        action('音频信息',cmd('script-message-to','viewer_audio','toggle-info'),'I'),
        toggle('静音','mute'),
        submenu('音轨',function() return tracks('audio') end),
        action('复制音频文件',cmd('script-message-to','viewer_clipboard','copy-file'),'Ctrl+C'),
        action('在资源管理器中显示',cmd('script-message-to','viewer_audio','reveal')),
        action('打开媒体文件…',function() helper('open') end),
        action(bool('fullscreen') and '退出全屏' or '全屏',cmd('no-osd','cycle','fullscreen'),'F11'),
        toggle('窗口置顶','ontop'),update_action(),command('退出播放器','quit'),
    } end
    if photo then return {
        action(mp.get_property_native('user-data/viewer/image-stream',{}).active and '复制当前可见区域' or '复制图片',cmd('script-message-to','viewer_clipboard','copy-image'),'Ctrl+C'),
        action('复制图片文件',cmd('script-message-to','viewer_clipboard','copy-file')),
        action('打开图片…',function() helper('open') end),
        command('上一张图片','script-message-to','viewer_playback','adjacent','-1'),
        command('下一张图片','script-message-to','viewer_playback','adjacent','1'),
        action('查找 / 选择图片',cmd('script-binding','select/select-playlist')),
        flatten(),
        command('顺时针旋转','cycle-values','video-rotate','90','180','270','0'),
        action('放大图片',cmd('script-message-to','viewer_ui','zoom-center',.16)),
        action('缩小图片',cmd('script-message-to','viewer_ui','zoom-center',-.16)),
        action('适应窗口',cmd('script-binding','viewer_ui/reset-image')),
        action('原始大小（1:1）',cmd('script-message-to','viewer_ui','actual-size'),'1'),
        action(bool('fullscreen') and '退出全屏' or '全屏查看',cmd('no-osd','cycle','fullscreen'),'F11'),
        action('图片信息',cmd('script-message-to','viewer_ui','toggle-info'),'I'),
        toggle('窗口置顶','ontop'),
        update_action(),command('关闭窗口','quit'),
    } end
    return {
        action(bool('pause') and '播放' or '暂停',cmd('no-osd','cycle','pause'),'空格'),
        flatten(),
        submenu('打开',function() return {action('打开媒体文件…',function() helper('open') end),action('加载字幕…',function() helper('subtitle') end),command('停止播放','stop')} end),
        submenu('播放列表',function() return {
            action('搜索 / 选择播放项目',cmd('script-binding','select/select-playlist')),
            command('上一个文件','script-message-to','viewer_playback','adjacent','-1'),command('下一个文件','script-message-to','viewer_playback','adjacent','1'),
            action('循环列表',cmd('cycle-values','loop-playlist','inf','no'),nil,mp.get_property('loop-playlist')~='no'),
            command('打乱顺序','script-message-to','viewer_playback','shuffle')} end),
        submenu('播放控制',function()
            local rates={};for _,v in ipairs({.5,.75,1,1.25,1.5,2,3}) do rates[#rates+1]=action(v..'×',cmd('no-osd','set','speed',v),nil,mp.get_property_number('speed')==v) end
            return {submenu('播放速度',function() return rates end),command('后退 5 秒','seek',-5,'relative+exact'),command('前进 5 秒','seek',5,'relative+exact'),
                command('上一帧','frame-back-step'),command('下一帧','frame-step'),
                action('循环当前文件',cmd('cycle-values','loop-file','inf','no'),nil,mp.get_property('loop-file')~='no')}
        end),
        submenu('章节',chapters),
        submenu(photo and '图片' or '视频',function() return {submenu('视频轨道',function() return tracks('video') end),
            command('顺时针旋转','cycle-values','video-rotate','90','180','270','0'),
            command('放大','add','video-zoom',.16),command('缩小','add','video-zoom',-.16),
            action('重置视图',cmd('script-binding','viewer_ui/reset-image')),
            submenu('画面比例',function() return {command('原始比例','set','video-aspect-override','-1'),command('16:9','set','video-aspect-override','16:9'),command('4:3','set','video-aspect-override','4:3')} end)} end),
        submenu('音频',function() return {toggle('静音','mute'),command('增大音量','add','volume',5),command('减小音量','add','volume',-5),
            submenu('音轨',function() return tracks('audio') end),command('音频提前 0.1 秒','add','audio-delay',-.1),command('音频延后 0.1 秒','add','audio-delay',.1),command('重置音频延迟','set','audio-delay',0)} end),
        submenu('字幕',function() return {toggle('显示字幕','sub-visibility'),submenu('字幕轨道',function() return tracks('sub') end),
            action('加载字幕…',function() helper('subtitle') end),command('字幕提前 0.1 秒','add','sub-delay',-.1),command('字幕延后 0.1 秒','add','sub-delay',.1),
            command('重置字幕延迟','set','sub-delay',0),command('增大字幕','add','sub-scale',.1),command('缩小字幕','add','sub-scale',-.1)} end),
        submenu('窗口',function() return {action(bool('fullscreen') and '退出全屏' or '全屏',cmd('no-osd','cycle','fullscreen'),'F11'),
            action(bool('window-maximized') and '还原窗口' or '最大化',cmd('script-message-to','viewer_ui','toggle-window-size')),
            toggle('窗口置顶','ontop'),command('最小化','set','window-minimized','yes')} end),
        action('复制视频文件',cmd('script-message-to','viewer_clipboard','copy-file'),'Ctrl+C'),
        action('媒体信息',cmd('script-message-to','viewer_ui','toggle-info'),'I'),
        action('截图另存为…',cmd('script-message-to','viewer_feedback','screenshot'),'S'),
        submenu('配置方案',function()
            local entries={};for _,p in ipairs(mp.get_property_native('profile-list') or {}) do
                if p.name~='default' and p.name~='pseudo-gui' then entries[#entries+1]=command(p['profile-desc'] or p.name,'apply-profile',p.name) end
            end;return entries
        end),
        update_action(),command('退出播放器','quit'),command('保存进度并退出','quit-watch-later'),
    }
end
return root
