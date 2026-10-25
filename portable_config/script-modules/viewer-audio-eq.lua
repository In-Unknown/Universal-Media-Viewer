-- Ten-band equalizer and real FFmpeg DSP, scoped to audio mode only.
local utils=require 'mp.utils'
local M={enabled=false,preset='无',bands={0,0,0,0,0,0,0,0,0,0},bass=0,treble=0,depth=50,intensity=0,environment='无'}
M.frequencies={31,63,125,250,500,1000,2000,4000,8000,16000}
M.labels={'31','63','125','250','500','1k','2k','4k','8k','16k'}
M.presets={{'无',{0,0,0,0,0,0,0,0,0,0}},{'流行',{-1,1,3,4,2,0,-1,-1,1,2}},
 {'摇滚',{4,3,2,0,-1,-1,1,3,4,4}},{'古典',{2,1,0,-1,-1,0,1,2,3,3}},
 {'人声',{-3,-2,-1,1,3,4,3,1,0,-1}},{'低音增强',{6,5,4,2,0,0,0,0,0,0}}}
M.environments={'无','浴室','教堂','演唱会','大厅','房间'}
local echoes={['浴室']='35|62|90:0.25|0.18|0.12',['教堂']='90|180|360|640:0.30|0.24|0.15|0.08',
 ['演唱会']='45|110|240:0.25|0.18|0.10',['大厅']='60|130|280:0.24|0.17|0.09',['房间']='18|35|52:0.18|0.12|0.06'}
local savepath=mp.find_config_file('script-opts') or utils.join_path(mp.find_config_file('.'),'script-opts')
savepath=utils.join_path(savepath,'viewer-audio-eq.json')
local f=io.open(savepath,'rb')
if f then
    local saved=utils.parse_json(f:read('*a'));f:close()
    if saved then
        for i=1,10 do M.bands[i]=math.max(-12,math.min(12,tonumber((saved.bands or {})[i]) or 0)) end
        for _,k in ipairs({'bass','treble'}) do M[k]=math.max(-12,math.min(12,tonumber(saved[k]) or 0)) end
        for _,k in ipairs({'depth','intensity'}) do M[k]=math.max(0,math.min(100,tonumber(saved[k]) or M[k])) end
        if echoes[saved.environment] then M.environment=saved.environment end
        M.preset=saved.preset or '自定义'
    end
end
local pending
function M.apply()
    if not M.enabled then return end
    local chain={};local headroom=math.max(0,M.bass)+math.max(0,M.treble)
    for _,gain in ipairs(M.bands) do headroom=math.max(headroom,gain+math.max(0,M.bass)+math.max(0,M.treble)) end
    if headroom>0 then chain[#chain+1]=string.format('volume=%.2fdB',-headroom) end
    local rate=mp.get_property_number('audio-params/samplerate',48000)
    for i,hz in ipairs(M.frequencies) do
        if math.abs(M.bands[i])>.01 and hz<rate/2 then chain[#chain+1]=string.format('equalizer=f=%d:t=o:w=1:g=%.2f',hz,M.bands[i]) end
    end
    if M.bass~=0 then chain[#chain+1]=string.format('bass=g=%.2f:f=100',M.bass) end
    if M.treble~=0 then chain[#chain+1]=string.format('treble=g=%.2f:f=5000',M.treble) end
    if M.intensity>0 and mp.get_property_number('audio-params/channel-count',2)==2 then
        chain[#chain+1]=string.format('stereowiden=delay=%.2f:feedback=%.3f:crossfeed=%.3f:drymix=1',1+M.depth*.5,M.intensity*.003,M.intensity*.002)
    end
    if echoes[M.environment] then chain[#chain+1]='aecho=0.8:0.75:'..echoes[M.environment] end
    if #chain==0 then
        for _,v in ipairs(mp.get_property_native('af') or {}) do if v.label=='viewer-audio-eq' then mp.commandv('no-osd','af','remove','@viewer-audio-eq');break end end
    else
        chain[#chain+1]='alimiter=limit=0.98:level=false'
        local ok,err=mp.commandv('no-osd','af','add','@viewer-audio-eq:lavfi=['..table.concat(chain,',')..']')
        if not ok then mp.msg.error(err) end
    end
    mp.set_property_native('user-data/viewer/audio-eq',{preset=M.preset,bands=M.bands,bass=M.bass,treble=M.treble,depth=M.depth,intensity=M.intensity,environment=M.environment})
end
function M.schedule()
    if pending then pending:kill() end
    pending=mp.add_timeout(.12,M.apply)
end
function M.set(kind,value,index)
    if kind=='band' then M.bands[index]=math.max(-12,math.min(12,value));M.preset='自定义'
    elseif kind=='bass' or kind=='treble' then M[kind]=math.max(-12,math.min(12,value))
    else M[kind]=math.max(0,math.min(100,value)) end
    M.schedule()
end
function M.choose(index)
    local p=M.presets[index];M.preset=p[1];for i=1,10 do M.bands[i]=p[2][i] end;M.schedule()
end
function M.reset()
    M.bass=0;M.treble=0;M.depth=50;M.intensity=0;M.environment='无';M.choose(1)
end
function M.save()
    local out=io.open(savepath,'wb');if not out then return false end
    out:write(utils.format_json({preset=M.preset,bands=M.bands,bass=M.bass,treble=M.treble,depth=M.depth,intensity=M.intensity,environment=M.environment}));out:close();return true
end
function M.mode(enabled)
    M.enabled=enabled
    if pending then pending:kill() end
    if enabled then M.schedule()
    else
        for _,v in ipairs(mp.get_property_native('af') or {}) do if v.label=='viewer-audio-eq' then mp.commandv('no-osd','af','remove','@viewer-audio-eq');break end end
    end
end
return M
