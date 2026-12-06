-- Translate presentation text only. Command identifiers and user data stay intact.
local M={}
local prompts={
    ['Select a playlist entry:']='选择播放项目：',
    ['Select an audio track:']='选择音轨：',
    ['Select an audio device:']='选择音频输出设备：',
    ['Select a subtitle track:']='选择字幕轨道：',
    ['Select a secondary subtitle track:']='选择第二字幕轨道：',
    ['Select a video track:']='选择视频轨道：',
    ['Select a track:']='选择轨道：',
    ['Select a chapter:']='选择章节：',
    ['Select an edition:']='选择版本：',
    ['Select a subtitle line:']='选择字幕行：',
    ['Select a secondary subtitle line:']='选择第二字幕行：',
    ['Select a key binding:']='选择快捷键：',
}
function M.prompt(value) return prompts[value] or value end
-- Prefix-scoped templates: never translate paths, codec names, quoted track
-- titles or arbitrary print-text output. Raw diagnostic files remain intact.
local diagnostics={
    ["Failed to query swap chain's output information"]='无法查询交换链对应的显示器输出信息。',
    ["Composition swap chains require DXGI 1.2 or later"]='合成交换链需要 DXGI 1.2 或更高版本。',
    ['Displaying cover art. Use --no-audio-display to prevent this.']='正在显示音频封面；使用 --no-audio-display 可禁用封面显示。',
    ['Using software decoding.']='正在使用软件解码。',
    ['Hardware decoding failed. Falling back to software decoding.']='硬件解码失败，正在改用软件解码。',
    ['Video: no video']='视频：没有视频轨道', ['Audio: no audio']='音频：没有音频轨道',
    ['No video or audio streams selected.']='没有选中的视频或音频流。',
    ['No video or audio streams selected. Uninitializing.']='没有选中的视频或音频流，正在释放播放器资源。',
    ['No video or audio streams found.']='未找到视频或音频流。',
    ['Failed to recognize file format.']='无法识别文件格式。',
    ['Failed to initialize a video decoder for codec.']='无法为该编码初始化视频解码器。',
    ['Audio output initialization failed.']='音频输出初始化失败。',
    ['Error opening/initializing the selected video_out (--vo) device.']='无法打开或初始化指定的视频输出设备（--vo）。',
    ['Could not initialize video chain.']='无法初始化视频处理链。',
    ['Falling back to software decoding.']='正在改用软件解码。',
    ['Using hardware decoding.']='正在使用硬件解码。',
    ['Invalid UTF-8 detected, blindingly assuming Latin-1.']='检测到无效 UTF-8 编码，尝试按 Latin-1 解读。',
    ['Unable to install gap clock']='无法安装播放间隔时钟。',
    ['URL detected.']='检测到网络地址。', ['Approximating file size...']='正在估算文件大小……',
    ['Unable to retrieve file size.']='无法获取文件大小。',
    ['Download completed']='下载完成', ['Download failed']='下载失败',
    ["Locale JSON: 'default' is a reserved language key and cannot be overridden. Skipping."]="语言配置中的 default 为保留项，不能覆盖，已跳过。",
    ["ERROR: can't find the default language or the one set by user_opts."]='找不到默认语言或用户指定的语言。',
    ['seek_handle_size must be 0 or higher. Setting it to 0 (minimum).']='seek_handle_size 必须大于或等于 0，已设为 0。',
    ["thumbfast-info: received json didn't produce a table with thumbnail information"]='thumbfast-info：收到的 JSON 不包含有效的缩略图信息。',
}
local function diagnostic(value)
    local prefix,body=value:match('^(%[[^%c]-%] )(.*)$')
    if not prefix then return nil end
    if diagnostics[body] then return prefix..diagnostics[body] end
    local reason=body:match('^Exiting%.%.%. %((.-)%)$')
    if reason then
        local reasons={Quit='用户退出',['End of file']='播放结束',Errors='发生错误',['Some errors happened']='播放中发生错误'}
        return prefix..'正在退出（'..(reasons[reason] or reason)..'）。'
    end
    local rules={
        {'^Playing: (.*)$','正在播放：%1'},
        {'^Resuming playback%. This behavior can be disabled with %-%-no%-resume%-playback%.$','正在恢复上次播放位置；可用 --no-resume-playback 禁用。'},
        {'^Using hardware decoding %((.-)%)%.$','使用硬件解码（%1）。'},
        {'^Using software decoding %((.-)%)%.$','使用软件解码（%1）。'},
        {'^Cannot load libcuda%.dll$','无法加载 libcuda.dll。'},
        {'^Could not open/initialize audio device %-> no sound%.$','无法打开或初始化音频设备，当前没有声音。'},
        {'^Failed to open (.*)%.$','无法打开 %1。'},
        {'^Error opening file (.*)%.$','打开文件失败：%1。'},
        {'^Failed to initialize (.*)$','初始化失败：%1'},
        {'^Could not load (.*)$','无法加载 %1'},
        {'^JSON parse error:(.*)$','JSON 解析错误：%1'},
        {"^Locale data for language '(.*)' is not in the correct format%.$",'语言 %1 的配置格式不正确。'},
        {"^language '(.*)' not found%. Ignoring%.$",'未找到语言 %1，已忽略。'},
        {"^Ignoring unknown visibility mode '(.*)'$",'忽略未知的可见性模式：%1'},
        {"^Ignoring unknown visibility mode '(.*)' in list$",'忽略列表中未知的可见性模式：%1'},
        {"^(%S+) value '(.*)' is invalid%. Resetting to '(.*)'%.$",'%1 的值 %2 无效，已恢复为 %3。'},
        {"^'(.*)' is not a valid color for seek_handle_border_color, border disabled$",'%1 不是有效的 seek_handle_border_color 颜色，已停用边框。'},
        {"^'(.*)' is not a valid color$",'%1 不是有效颜色。'},
        {'^Executing: (.*)$','正在执行：%1'}, {'^Download size: (.*)$','下载大小：%1'},
    }
    for _,rule in ipairs(rules) do
        local result,n=body:gsub(rule[1],rule[2]);if n>0 then return prefix..result end
    end
end
function M.log(value)
    local warnings={
        ['[modernz] sub_margins conflict: add watch-later-options-remove=sub-pos to mpv.conf']=
            '[modernz] 字幕位置管理冲突：自动避让控制栏的临时字幕位置可能被播放记忆保存。建议在 mpv.conf 中添加 watch-later-options-remove=sub-pos。',
        ['[modernz] osd_margins conflict: add watch-later-options-remove=osd-margin-y to mpv.conf']=
            '[modernz] 屏幕提示边距管理冲突：临时边距可能被播放记忆保存。建议在 mpv.conf 中添加 watch-later-options-remove=osd-margin-y。',
        ['[modernz] keeponpause requires showonpause. Setting showonpause=yes.']=
            '[modernz] keeponpause 需要启用 showonpause，已自动设置 showonpause=yes。',
    }
    if warnings[value] then return warnings[value] end
    local translated=diagnostic(value)
    if translated then return translated end
    if value:match('^Available commands:\n') then
        value=value:gsub('^Available commands:', '可用命令：')
        value=value:gsub('Use "help command" to show information about a command%.',
            '输入 "help 命令名" 查看对应命令的说明（例如 help seek）。')
        return value:gsub('ESC or Ctrl%+d exits the console%.','按 Esc 或 Ctrl+D 关闭控制台。')
    end
    local name=value:match('^No command matches "(.*)"!$')
    if name then return '没有匹配 "'..name..'" 的命令！' end
    if value:match('^Command "[^"\n]+"') then
        value=value:gsub('^Command "([^"\n]+)"','命令 "%1"')
        value=value:gsub(' %(optional%)','（可选）')
        value=value:gsub('This command supports variable arguments%.','此命令支持可变数量的参数。')
        -- Type labels are documentation; retain the original type for reference.
        local types={String='字符串',Integer='整数',Number='数值',Flag='布尔值',Time='时间',Choice='选项'}
        for kind,label in pairs(types) do value=value:gsub('%('..kind..'%)','('..label..' / '..kind..')') end
        return value
    end
    -- Startup lines are buffered player diagnostics, not executed commands.
    local player=value:match('^%[cplayer%] (.*)$')
    if player then
        local output=player:match('^VO: (.*)$')
        if output then return '[播放器/cplayer] 视频输出（VO）：'..output end
        output=player:match('^AO: (.*)$')
        if output then return '[播放器/cplayer] 音频输出（AO）：'..output end
        local labels={Image='图片',Video='视频',Audio='音频',Subs='字幕'}
        for kind,label in pairs(labels) do
            local lead,tail=player:match('^(.-)'..kind..'(%s+%-%-[vas]id=.*)$')
            if lead and (lead:match('^%s*$') or lead:match('^%s*●%s*$') or lead:match('^%s*○%s*$')) then
                tail=tail:gsub('%[external%]$','[外部轨道]'):gsub('%[default%]$','[默认轨道]')
                return '[播放器/cplayer] '..lead..label..tail
            end
        end
        local decoder=player:match('^Using hardware decoding %((.-)%)%.$')
        if decoder then return '[播放器/cplayer] 使用硬件解码（'..decoder..'）。' end
    end
    -- Only known parser diagnostics are localized; never rewrite arbitrary logs.
    local prefix,body=value:match('^(%[input%] )(.*)$')
    if not prefix then return value end
    if body=='Command name missing.' then return prefix..'缺少命令名称。' end
    local command=body:match("^Command '(.*)' not found%.$")
    if command then return prefix..'找不到命令 "'..command..'"。' end
    local cmd,arg=body:match('^Command ([%w_%-]+): required argument ([%w_%-]+) not set%.$')
    if cmd then return prefix..'命令 '..cmd..'：缺少必需参数 '..arg..'。' end
    cmd,arg=body:match('^Command ([%w_%-]+): no argument ([%w_%-]+)%.$')
    if cmd then return prefix..'命令 '..cmd..'：不存在参数 '..arg..'。' end
    cmd,arg=body:match('^Command ([%w_%-]+): error in argument (%d+)%.$')
    if cmd then return prefix..'命令 '..cmd..'：第 '..arg..' 个参数有误。' end
    return value
end
return M
