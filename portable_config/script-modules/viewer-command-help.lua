-- Descriptions are display metadata; signatures come from this mpv binary.
local M={}
local descriptions={
 ['viewer-directory-list']='按目录顺序补全播放列表，并保留当前播放位置',
 ['viewer-scene-status']='读取原生场景状态',['viewer-scene-enable']='启用原生场景协议',
 ['viewer-scene-submit']='提交完整原生场景',['viewer-scene-part']='提交界面场景组件',
 ['viewer-scene-upload']='上传原生位图资源',['viewer-scene-release']='释放位图资源句柄',
 ['viewer-window-target']='请求原生窗口状态',
 help='查看中文说明、参数和示例',cls='清空命令行显示记录',seek='跳转播放位置',set='设置属性值',add='增减属性值',multiply='按倍数调整属性',cycle='循环切换属性',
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
local prefixes={['no-osd']='执行时不显示屏幕提示',['osd-auto']='使用命令默认的屏幕提示',
 ['osd-bar']='以进度条显示操作结果',['osd-msg']='以文字显示操作结果',['osd-msg-bar']='显示文字和进度条',
 raw='不展开参数中的属性表达式',['expand-properties']='展开参数中的属性表达式',
 repeatable='允许按住按键连续执行',nonrepeatable='禁止按住按键重复执行',
 async='异步执行后面的命令',sync='同步执行后面的命令'}
local commands
function M.get(name)
    if not commands then
        commands={}
        for _,cmd in ipairs(mp.get_property_native('command-list',{})) do commands[cmd.name]=cmd end
        commands.help={name='help',args={{name='command',type='String',optional=true}}}
        commands.cls={name='cls',args={}}
        for name,description in pairs(prefixes) do
            commands[name]={name=name,args={{name='command',type='String'}}}
            descriptions[name]=description
        end
    end
    local cmd=commands[name];if not cmd then return nil end
    local args={}
    for _,arg in ipairs(cmd.args or {}) do
        local value=arg.name..':'..arg.type
        args[#args+1]=arg.optional and ('['..value..']') or ('<'..value..'>')
    end
    if cmd.vararg then args[#args+1]='[更多参数（可重复）]' end
    return {name=name,description=descriptions[name] or '执行此播放器命令',signature=#args>0 and table.concat(args,' ') or '（无参数）'}
end
local argument_labels={
 command='要查看的命令名称',target='目标位置或数值',flags='执行方式标记',legacy='旧版兼容标记',
 name='属性或项目名称',value='要设置的值',amount='增减量',factor='乘数',direction='方向',
 url='媒体路径或网络地址',filename='文件路径',file='文件路径',index='列表索引（从 0 开始）',
 text='文字内容',duration='显示时长（毫秒）',level='显示级别',id='项目或轨道标识',
 mode='操作模式',args='附加参数',options='附加选项',target_command='接收方命令',
 key='按键名称',section='输入区域名称',profile='配置方案名称',data='数据内容',
 x='横坐标',y='纵坐标',width='宽度',height='高度',w='宽度',h='高度',
 scale='缩放比例',start='起始位置',end_time='结束时间',endtime='结束时间',
}
local type_labels={String='字符串',Integer='整数',Number='数值',Flag='布尔值',Flags='可组合标记',Time='时间（秒）',Choice='枚举选项',
 ['String list']='字符串列表',['Key/value list']='键值列表',Node='结构化数据',ByteSize='字节数'}
local details={
 help={'help 和 help all 均列出全部命令；help 命令名 查看完整参数和示例。','help；help all；help seek'},
 cls={'只清空当前控制台记录，不删除命令历史，不改变播放或图片状态。Ctrl+L 也可清屏。','cls'},
 seek={'target 为秒数；relative 相对当前位置，absolute 跳到指定时间，absolute-percent 按百分比跳转。exact 精确定位，keyframes 定位到关键帧。','seek 10 relative；seek 90 absolute；seek 50 absolute-percent'},
 set={'将指定属性设为给定值。属性名称和 yes/no 等取值必须保留英文；含空格的值请加双引号。','set pause yes；set volume 50；set speed 1'},
 add={'在属性当前值上增加 amount；负数表示减少。单位由属性决定。','add volume -5；add speed 0.1'},
 multiply={'将属性当前值乘以 factor。','multiply speed 1.1'},
 cycle={'循环切换属性的可选值，常用于布尔属性。','cycle pause；cycle mute；cycle fullscreen'},
 ['cycle-values']={'依次切换到列出的值；再次调用会前进到下一个值。','cycle-values speed 1 1.5 2'},
 loadfile={'默认替换当前媒体。append 追加到列表；append-play 追加并在空闲时开始播放。文件路径含空格时加双引号。','loadfile "C:/示例/图片.png"；loadfile "C:/示例/视频.mp4" append'},
 loadlist={'从列表文件读取播放项目；append 可追加，replace 替换列表。','loadlist "C:/示例/列表.m3u" append'},
 ['playlist-next']={'按当前列表切换下一项。force 允许越过列表边界并结束播放，weak 在边界处保持当前项。','playlist-next weak'},
 ['playlist-prev']={'按当前列表切换上一项。weak 在列表边界处保持当前项。','playlist-prev weak'},
 ['playlist-play-index']={'索引从 0 开始；这与界面上从 1 开始的序号不同。','playlist-play-index 0'},
 ['playlist-remove']={'从播放列表移除索引对应的项目，不删除磁盘文件。','playlist-remove 2'},
 ['playlist-clear']={'从列表移除当前播放项目之外的项目，不删除磁盘文件。','playlist-clear'},
 ['show-text']={'在画面上短暂显示文字；duration 的单位是毫秒。${属性名} 可展开当前属性。','show-text "音量：${volume}" 2000'},
 ['print-text']={'将文字输出到控制台；${属性名} 可展开当前属性，输出原文不会被随意改写。','print-text "${path}"'},
 screenshot={'按当前截图配置保存图片。subtitles 包含字幕，video 不含字幕，window 包含窗口 OSD。','screenshot video'},
 ['screenshot-to-file']={'保存到指定路径；第二参数可选 video、subtitles 或 window。','screenshot-to-file "C:/示例/截图.png" video'},
 ['frame-step']={'前进一帧并暂停；适用于视频和动图。','frame-step'},
 ['frame-back-step']={'后退一帧并暂停；需要重新解码时可能较慢。','frame-back-step'},
 ['ab-loop']={'依次设置 A 点、B 点、取消循环。A/B 循环在两个时间点之间反复播放。','ab-loop'},
 quit={'退出当前播放器。','quit'}, stop={'停止当前媒体，是否保留窗口由播放器空闲配置决定。','stop'},
 ['sub-add']={'添加外部字幕；select 立即选中，auto 由播放器决定，cached 复用已加载字幕。','sub-add "C:/示例/字幕.srt" select'},
 ['apply-profile']={'应用 mpv.conf 中命名的配置段；restore 恢复可恢复的方案。','apply-profile "方案名"'},
 ['script-message-to']={'向指定脚本发送消息；后续消息名称和参数由目标脚本定义。','script-message-to viewer_ui toggle-info'},
}
function M.help(param)
    param=(param or ''):match('^%s*(.-)%s*$')
    M.get('help')
    if param=='' or param=='all' then
        local names,prefix_names={},{}
        for name in pairs(commands) do
            local list=prefixes[name] and prefix_names or names
            list[#list+1]=name
        end
        table.sort(names);table.sort(prefix_names)
        local out={
            '命令行中文帮助 —— 完整列表', '', '使用方法：',
            '  • help / help all：显示下面的全部命令，不省略项目。',
            '  • help seek：查看某个命令的用途、参数和逐行示例。',
            '  • 滚轮或 Shift+↑ / Shift+↓：浏览输出；↑ / ↓ 或 PgUp / PgDn：命令历史。',
            '  • Tab / Shift+Tab：应用补全；回车：执行输入原文；cls / Ctrl+L：清屏。',
            '  • <参数:类型> 为必需，[参数:类型] 为可选；命令和参数值保持英文。',
            '', '可用命令（共 '..#names..' 项）：',
        }
        for i,name in ipairs(names) do out[#out+1]=string.format('  %d. %s —— %s',i,name,M.get(name).description) end
        out[#out+1]='';out[#out+1]='命令前缀（放在命令名前，不单独执行）：'
        for _,name in ipairs(prefix_names) do out[#out+1]='  • '..name..' —— '..prefixes[name] end
        out[#out+1]='';out[#out+1]='完整列表结束。输入 help 命令名 查看具体说明，例如 help seek。'
        return table.concat(out,'\n')
    end
    local name=commands[param] and param
    if not name then
        local matches={}
        for key in pairs(commands) do if key:find(param,1,true) then matches[#matches+1]=key end end
        table.sort(matches)
        if #matches==1 then name=matches[1]
        elseif #matches>1 then return '匹配到多个命令，请使用完整名称：\n  • '..table.concat(matches,'\n  • ')
        else return '没有匹配 "'..param..'" 的命令。输入 help all 查看列表。' end
    end
    local row=M.get(name);local cmd=commands[name]
    local out={row.name..' —— '..row.description,'','用法：','  '..row.name..' '..row.signature,'','说明：'}
    if prefixes[name] then out[#out+1]='这是命令前缀，放在实际命令名前，例如 no-osd set volume 50。' end
    if details[name] then out[#out+1]=details[name][1] end
    out[#out+1]='';out[#out+1]='参数：'
    if #(cmd.args or {})==0 then out[#out+1]='  • 无参数。' end
    for _,arg in ipairs(cmd.args or {}) do
        out[#out+1]='  • '..arg.name..'：'..(argument_labels[arg.name] or '此命令的 '..arg.name..' 参数')..
            '；'..(type_labels[arg.type] or arg.type)..'；'..(arg.optional and '可选' or '必需')
    end
    if cmd.vararg then out[#out+1]='可重复参数：允许继续填写多个值。' end
    if name:match('^viewer%-') then out[#out+1]='这是界面与原生渲染器之间的内部协议命令，通常不需要手动调用。' end
    if details[name] then
        out[#out+1]='';out[#out+1]='示例（每行可单独输入）：'
        for example in (details[name][2]..'；'):gmatch('(.-)；') do out[#out+1]='  • '..example end
    end
    out[#out+1]=''
    out[#out+1]='参数名和类型来自当前运行内核；命令本体、选项值和路径不翻译。'
    return table.concat(out,'\n')
end
function M.context(prefix)
    local allowed={['no-osd']=true,['osd-auto']=true,['osd-bar']=true,['osd-msg']=true,['osd-msg-bar']=true,
        ['raw']=true,['expand-properties']=true,['repeatable']=true,['nonrepeatable']=true,['async']=true,['sync']=true,help=true}
    for token in prefix:gmatch('%S+') do if not allowed[token] then return false end end
    return true
end
local scroll_first,scroll_view
function M.reset_scroll() scroll_first=nil;scroll_view=nil end
function M.scroll(amount)
    if not scroll_view then return false end
    scroll_first=math.max(1,math.min(scroll_view.first+amount,scroll_view.total-scroll_view.count+1))
    return true
end
function M.draw(ass,list,x,y,width,limit,line_height,style,selected,highlight,selected_style,escape,view_top,view_bottom,values_only)
    local rows={}
    for _,name in ipairs(list) do
        local row=values_only and {name=name} or M.get(name);if not row then return nil end
        rows[#rows+1]=row
    end
    if #rows==0 then return nil end
    if limit<3 then return 0 end
    local count=math.max(1,math.min(#rows,8,limit-2))
    selected=math.max(1,selected or 1)
    local first=math.max(1,math.min(scroll_first or (selected-math.floor(count/2)),#rows-count+1))
    scroll_view={first=first,total=#rows,count=count}
    local widths=values_only and {width,0,0} or {width*.25,width*.30,width*.45}
    local positions={x,x+widths[1],x+widths[1]+widths[2]}
    local bottom=y-1.25*line_height
    local top=bottom-(count+1)*line_height
    local function cell(value,column,baseline,lit)
        local left,right=positions[column],positions[column]+widths[column]-10
        ass:new_event();ass:an(1);ass:pos(left,baseline)
        ass:append(style..'{\\q2\\clip('..left..','..math.max(view_top,baseline-line_height)..','..right..','..math.min(view_bottom,baseline)..')}')
        -- All columns use the same font size, independent of window width.
        if lit then ass:append(selected_style()) end
        ass:append(escape(value))
    end
    cell((values_only and '候选参数  ' or '命令  ')..first..'–'..(first+count-1)..' / '..#rows,1,top+line_height,false)
    if not values_only then
        cell('中文解释',2,top+line_height,false);cell('参数结构：<必需> [可选]',3,top+line_height,false)
    end
    local public={}
    for i=1,count do
        local index=first+i-1;local row=rows[index];local baseline=top+(i+1)*line_height
        cell(row.name,1,baseline,highlight(index))
        if not values_only then cell(row.description,2,baseline,false);cell(row.signature,3,baseline,false) end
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
    if first+count-1<#rows then shade(bottom,false) end
    mp.set_property_native('user-data/viewer/command-completions',{rows=public,first=first,total=#rows,selected=selected,top=top,bottom=bottom})
    return count+1,top,bottom
end
return M
