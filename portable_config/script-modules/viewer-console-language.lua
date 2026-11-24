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
