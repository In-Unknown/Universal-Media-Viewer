local base=assert(loadfile(mp.find_config_file('script-modules/viewer-video-info.lua')))()
local M={}
function M.read(item)
    local sections=base.read();local result={}
    for _,s in ipairs(sections) do
        if not s.title:match('^视频') then result[#result+1]=s end
    end
    if not item then return result end
    local rows={}
    local function row(k,v) if v and v~='' and v~='0' then rows[#rows+1]={key=k,value=tostring(v)} end end
    local t=item.tags or {}
    for _,v in ipairs({{'album_artist','专辑艺术家'},{'composer','作曲'},{'performer','演奏者'},
        {'track','曲目编号'},{'disc','唱片编号'},{'date','发行日期'},{'bpm','速度 BPM'},
        {'isrc','ISRC'},{'publisher','发行方'},{'replaygain_track_gain','曲目增益'},
        {'replaygain_album_gain','专辑增益'}}) do row(v[2],t[v[1]]) end
    for _,s in ipairs(item.streams or {}) do
        if s.codec_type=='audio' then
            local bits=math.max(tonumber(s.bits_per_raw_sample) or 0,tonumber(s.bits_per_sample) or 0)
            if bits and bits>0 then row('原始位深',bits..' bit') end
            row('声道布局',s.channel_layout)
            if s.codec_name=='flac' or s.codec_name=='alac' or s.codec_name=='ape' or (s.codec_name or ''):match('^pcm_') then row('音频压缩','无损') end
        elseif (s.disposition or {}).attached_pic==1 then
            row('内嵌封面',string.format('%s · %d × %d',(s.codec_name or ''):upper(),s.width or 0,s.height or 0))
        end
    end
    if #rows>0 then table.insert(result,math.min(3,#result+1),{title='录音与专辑',rows=rows}) end
    return result
end
return M
