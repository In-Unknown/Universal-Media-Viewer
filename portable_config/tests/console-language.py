"""Run production console with a display-output probe and synthetic commands."""
import time
from player_session import Player,ROOT
out=ROOT/'portable_config/cache/runtime/console-language';out.mkdir(parents=True,exist_ok=True)
probe=out/'console.lua'
probe.write_text("""local native=mp.command_native
mp.command_native=function(args,...)
 if type(args)=='table' and args.name=='osd-overlay' then
  local t=args.data or ''
  if t:find('图片  --vid=1',1,true) and t:find('视频输出（VO）',1,true) then mp.set_property_native('user-data/test/startup',true) end
  if t:find('关闭控制台',1,true) then mp.set_property_native('user-data/test/help',true) end
  if t:find('命令 "seek"',1,true) and t:find('可选',1,true) then mp.set_property_native('user-data/test/seek',true) end
  if t:find('没有匹配 "not_a_real_command"',1,true) then mp.set_property_native('user-data/test/error',true) end
 end
 return native(args,...)
end
local language=assert(loadfile(mp.find_config_file('script-modules/viewer-console-language.lua')))()
assert(language.log('[cplayer] AO: [wasapi] 48000Hz stereo 2ch float')=='[播放器/cplayer] 音频输出（AO）：[wasapi] 48000Hz stereo 2ch float')
assert(language.log('[cplayer] ● Video  --vid=1 (h264 1920x1080)')=='[播放器/cplayer] ● 视频  --vid=1 (h264 1920x1080)')
assert(language.log('[cplayer] ○ Audio  --aid=2 (aac)')=='[播放器/cplayer] ○ 音频  --aid=2 (aac)')
assert(language.log('[custom] VO: original')=='[custom] VO: original')
assert(language.log('[modernz] sub_margins conflict: add watch-later-options-remove=sub-pos to mpv.conf'):find('字幕位置管理冲突',1,true))
assert(language.log('[modernz] sub_margins conflict: add watch-later-options-remove=sub-pos to mpv.conf'):find('watch-later-options-remove=sub-pos',1,true))
assert(language.log('set pause no')=='set pause no')
assert(language.log('[custom] Available commands:')=='[custom] Available commands:')
assert(language.log("[input] Command 'fake' not found.")=='[input] 找不到命令 "fake"。')
assert(loadfile(mp.find_config_file('scripts/console.lua')))()
""",encoding='utf8')
with Player(out/'player',extra_args=['--load-scripts=no','--load-console=no','--script='+str(probe),str(ROOT/'portable_config/cache/runtime/flatten-playlist/source.png')]) as p:
 p.wait(lambda:p.prop('vo-configured'))
 def submit(text):
  p.cmd('script-message-to','commands','type',text,str(len(text)+1),'yes');p.wait(lambda:p.prop('user-data/mpv/console/open'))
  time.sleep(.08);p.cmd('keypress','ENTER')
 p.cmd('script-message-to','commands','type','','1','yes')
 p.wait(lambda:p.prop('user-data/test/startup'))
 submit('help');p.wait(lambda:p.prop('user-data/test/help'))
 submit('help seek');p.wait(lambda:p.prop('user-data/test/seek'))
 submit('help not_a_real_command');p.wait(lambda:p.prop('user-data/test/error'))
 submit('set pause no');p.wait(lambda:p.prop('pause') is False)
 print('PASS Chinese startup logs, help, parameter annotations, errors, original command execution and literal preservation')
