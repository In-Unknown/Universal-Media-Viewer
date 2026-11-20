local ranges=assert(loadfile(mp.find_config_file('script-modules/viewer-cache-ranges.lua')))()
local function check(cache,pos,seeking,expected)
    local actual=ranges.build(cache,100,pos,seeking)
    assert(#actual==#expected,require('mp.utils').format_json(actual))
    for i,r in ipairs(actual) do assert(r.start==expected[i][1] and r['end']==expected[i][2]) end
end
check({['cache-duration']=2,['cache-end']=12,['reader-pts']=10},9.5,false,{{9.5,12}})
check({['cache-duration']=2,['cache-end']=12,['reader-pts']=10},9.5,true,{{10,12}})
check({['seekable-ranges']={{start=0,['end']=2},{start=11,['end']=15}},
    ['cache-duration']=5,['cache-end']=15,['reader-pts']=10},9.5,false,{{0,2},{9.5,15}})
check({['seekable-ranges']={{start=0,['end']=2},{start=50,['end']=60}}},10,false,{{0,2},{50,60}})
check({['cache-duration']=2,['cache-end']=12,['reader-pts']=10},20,false,{{10,12}})
check({['cache-duration']=0,['cache-end']=12,['reader-pts']=10},9.5,false,{})
check({['cache-duration']=2,['cache-end']=12},9.5,false,{{9.5,12}})
check({['seekable-ranges']={{start=-5,['end']=2},{start=99,['end']=105},{start=8,['end']=3}}},0,false,{{0,2},{99,100}})
assert(#ranges.build({},0,0,false)==0)
mp.msg.info('PASS decoder queue, seek flush, disjoint ranges, stale tail and bounds')
mp.commandv('quit')
