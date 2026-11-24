-- Descriptions are display metadata; signatures come from this mpv binary.
local M={}
local descriptions={
 help='查看命令帮助',seek='跳转播放位置',set='设置属性值',add='增减属性值',multiply='按倍数调整属性',cycle='循环切换属性',
 ['cycle-values']='在指定值之间切换',['get-property']='读取属性',quit='退出播放器',['quit-watch-later']='保存播放位置并退出',
 loadfile='打开或追加媒体',loadlist='加载播放列表',stop='停止播放',['playlist-next']='播放下一项',['playlist-prev']='播放上一项',
 ['playlist-play-index']='播放指定列表项',['playlist-remove']='移除列表项',['playlist-move']='移动列表项',['playlist-clear']='清空其他列表项',
 ['playlist-shuffle']='打乱播放列表',['playlist-unshuffle']='恢复播放列表顺序',['playlist-next-playlist']='下一播放列表',['playlist-prev-playlist']='上一播放列表',
 screenshot='截图',['screenshot-to-file']='截图保存到文件',['screenshot-raw']='获取原始截图数据',['show-text']='显示屏幕文字',['show-progress']='显示播放进度',
 ['print-text']='输出文字到日志',['expand-text']='展开属性表达式',['expand-path']='展开配置路径',['escape-ass']='转义 ASS 文字',
 ['frame-step']='前进一帧并暂停',['frame-back-step']='后退一帧并暂停',['revert-seek']='返回上次跳转位置',
 ['ab-loop']='设置 A/B 循环点',['ab-loop-align-cache']='对齐循环点与缓存',['ab-loop-dump-cache']='保存循环区间缓存',['dump-cache']='保存媒体缓存',
 ['sub-add']='添加字幕',['sub-remove']='移除字幕',['sub-reload']='重新加载字幕',['sub-seek']='跳到字幕时间点',['sub-step']='调整字幕同步',
 ['audio-add']='添加外部音轨',['audio-remove']='移除外部音轨',['audio-reload']='重新加载音轨',['video-add']='添加外部视频轨道',
 ['video-remove']='移除视频轨道',['video-reload']='重新加载视频轨道',['ao-reload']='重新初始化音频输出',
 af='修改音频滤镜链',vf='修改视频滤镜链',['af-command']='向音频滤镜发送命令',['vf-command']='向视频滤镜发送命令',
 ['apply-profile']='应用配置方案',['load-config-file']='读取配置文件',['load-input-conf']='读取快捷键配置',['load-script']='加载脚本',
 ['script-message']='向所有脚本发送消息',['script-message-to']='向指定脚本发送消息',['script-binding']='调用脚本绑定',
 ['change-list']='修改列表属性',['define-section']='定义输入区域',['enable-section']='启用输入区域',['disable-section']='停用输入区域',
 ['keybind']='定义快捷键',keydown='模拟按键按下',keyup='模拟按键松开',keypress='模拟按键点击',mouse='模拟鼠标位置或点击',
 ['overlay-add']='添加位图覆盖层',['overlay-remove']='移除位图覆盖层',['osd-overlay']='更新屏幕覆盖层',
 ['run']='运行外部程序',subprocess='启动子进程',['begin-vo-dragging']='拖动播放器窗口',['context-menu']='打开原生菜单',
 ['write-watch-later-config']='保存播放记忆',['delete-watch-later-config']='删除播放记忆',['update-clipboard']='读取系统剪贴板',
 ['drop-buffers']='清空解码缓冲',['rescan-external-files']='重新查找外部轨道',['normalize-path']='规范化路径',
 ['notify-property']='发送属性变更通知',['flush-status-line']='刷新状态行',discnav='控制光盘菜单',ignore='不执行任何操作',del='删除属性项',
}
local commands
function M.get(name)
    if not commands then
        commands={}
        for _,cmd in ipairs(mp.get_property_native('command-list',{})) do commands[cmd.name]=cmd end
        commands.help={name='help',args={{name='command',type='String',optional=true}}}
    end
    local cmd=commands[name];if not cmd then return nil end
    local args={}
    for _,arg in ipairs(cmd.args or {}) do
        local value=arg.name..':'..arg.type
        args[#args+1]=arg.optional and ('['..value..']') or ('<'..value..'>')
    end
    if cmd.vararg then args[#args+1]='…' end
    return {name=name,description=descriptions[name] or '执行此播放器命令',signature=#args>0 and table.concat(args,' ') or '（无参数）'}
end
function M.context(prefix)
    local allowed={['no-osd']=true,['osd-auto']=true,['osd-bar']=true,['osd-msg']=true,['osd-msg-bar']=true,
        ['raw']=true,['expand-properties']=true,['repeatable']=true,['nonrepeatable']=true,['async']=true,['sync']=true,help=true}
    for token in prefix:gmatch('%S+') do if not allowed[token] then return false end end
    return true
end
function M.draw(ass,list,x,y,width,limit,line_height,style,selected,highlight,selected_style,escape,view_top,view_bottom)
    local rows={}
    for _,name in ipairs(list) do
        local row=M.get(name);if not row then return nil end
        rows[#rows+1]=row
    end
    if #rows==0 then return nil end
    local count=math.max(1,math.min(#rows,8,limit-1))
    selected=math.max(1,selected or 1)
    local first=math.max(1,math.min(selected-math.floor(count/2),#rows-count+1))
    local widths={width*.25,width*.30,width*.45}
    local positions={x,x+widths[1],x+widths[1]+widths[2]}
    local top=y-(count+1.5)*line_height
    local function cell(value,column,baseline,lit)
        local left,right=positions[column],positions[column]+widths[column]-10
        ass:new_event();ass:an(1);ass:pos(left,baseline)
        ass:append(style..'{\\q2\\clip('..left..','..math.max(view_top,baseline-line_height)..','..right..','..math.min(view_bottom,baseline)..')}')
        if column==3 then
            local font=tonumber(style:match('\\fs([%d.]+)')) or 26
            local size=math.max(font*.55,math.min(font,(right-left)/math.max(1,#value*.61)))
            ass:append('{\\fs'..size..'}')
        end
        if lit then ass:append(selected_style()) end
        ass:append(escape(value))
    end
    cell('命令  '..first..'–'..(first+count-1)..' / '..#rows,1,top+line_height,false)
    cell('中文解释',2,top+line_height,false);cell('参数结构：<必需> [可选]',3,top+line_height,false)
    local public={}
    for i=1,count do
        local index=first+i-1;local row=rows[index];local baseline=top+(i+1)*line_height
        cell(row.name,1,baseline,highlight(index))
        cell(row.description,2,baseline,false);cell(row.signature,3,baseline,false)
        public[#public+1]=row
    end
    local function shade(edge,up)
        for i=0,9 do
            ass:new_event();ass:pos(0,0);ass:an(7)
            ass:append(string.format('{\\bord0\\shad0\\1c&H101010&\\1a&H%02X&}',170+i*8))
            local yy=edge+(up and i or -i-1)*line_height/24
            ass:draw_start();ass:rect_cw(x,yy,x+width,yy+line_height/24);ass:draw_stop()
        end
    end
    if first>1 then shade(top+line_height,true) end
    if first+count-1<#rows then shade(y-.5*line_height,false) end
    mp.set_property_native('user-data/viewer/command-completions',{rows=public,first=first,total=#rows,selected=selected})
    return count+1
end
return M
