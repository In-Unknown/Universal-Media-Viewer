local function module(name) return assert(loadfile(mp.find_config_file('script-modules/'..name..'.lua')))() end
local language=module('viewer-console-language')
local help=module('viewer-command-help')
local layout=module('viewer-console-layout')
assert(language.log("[vo/gpu-next/d3d11] Failed to query swap chain's output information"):find('无法查询',1,true))
assert(language.log('[cplayer] Displaying cover art. Use --no-audio-display to prevent this.'):find('正在显示音频封面',1,true))
assert(language.log('[cplayer] Exiting... (Quit)'):find('用户退出',1,true))
local unchanged={'C:/private/Failed to query.png','set volume 50','custom text: Exiting... (Quit)','[custom] unrecognized diagnostic 0x123'}
for _,s in ipairs(unchanged) do assert(language.log(s)==s) end
local track="[cplayer] ● Image  --vid=1  'Exiting... (Quit)' (png 32x32)"
assert(language.log(track):find("'Exiting... (Quit)'",1,true))
assert(help.help('seek'):find('relative',1,true) and help.help('seek'):find('秒',1,true))
assert(help.help('cls'):find('不删除命令历史',1,true))
assert(help.help(''):find('help all',1,true))
local missing={}
for _,cmd in ipairs(mp.get_property_native('command-list')) do
    if help.get(cmd.name).description=='执行此播放器命令' then missing[#missing+1]=cmd.name end
end
assert(#missing==0,'Missing Chinese command descriptions: '..table.concat(missing,', '))
-- Audit every terminal-default message in the three synthetic startup runs.
-- OSD diagnostics are intentionally excluded by mpv's own commands script.
local audited=0
for _,mode in ipairs({'image','video','audio'}) do
    local path=mp.find_config_file('cache/runtime/console-canvas/'..mode..'/player.log')
    local file=path and io.open(path,'rb')
    if file then
        for line in file:lines() do
            local level,message=line:match('^%[[^%]]+%]%[([iwef])%](.*)$')
            if level and not message:match('^%[osd') and not message:find('[\128-\255]') then
                assert(language.log(message)~=message,'Untranslated synthetic startup message: '..message)
                audited=audited+1
            end
        end
        file:close()
    end
end
mp.set_property_native('user-data/viewer/console-startup-audited',audited)
local calls=0
local function measure(s) calls=calls+1;return #s end
local entry={text='abcdef\n中文中文'}
local rows=layout.wrap(entry,'test',6,measure)
assert(#rows==3 and rows[2]=='中文' and rows[3]=='中文')
local before=calls;layout.wrap(entry,'test',6,measure);assert(calls==before,'Rewrapped unchanged log')
local visible,offset,top,bottom=layout.rows({entry},1,1,'test',6,measure)
assert(#visible==1 and offset==1 and top and bottom)
mp.set_property_native('user-data/viewer/console-unit-pass',true)
