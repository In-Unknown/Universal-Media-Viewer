local parse=assert(loadfile(mp.get_property('working-directory')..'/portable_config/script-modules/viewer-lyrics.lua'))().parse
local ok,err=pcall(function()
    local lines,timed=parse('  {"t":0,"c":[{"tx":"作词: "}]}\n[00:01.00]{"t":1000,"c":[{"tx":"作曲: "}]}\n{"t":2000,"c": [broken\n[ar:artist]\n[00:02.5]Aankhein khuli ho ya ho band\n[00:04][00:06]Deedar unka hota hai\n')
    assert(timed and #lines==3 and lines[1].t==2.5 and lines[3].t==6)
    for _,l in ipairs(lines) do assert(not l.text:find('"t"',1,true)) end
    local plain,sync=parse('普通的无时间歌词\nSecond line');assert(#plain==2 and not sync)
    print('PASS metadata JSON/partial JSON suppressed; timed, repeated and plain lyrics preserved')
end)
if not ok then mp.msg.error(err) end
mp.add_timeout(.5,function() mp.commandv('quit',ok and 0 or 1) end)
