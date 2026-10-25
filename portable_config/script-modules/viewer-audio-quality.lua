-- File-parameter grading, not a claim about an original master or decoder output.
local M={}
function M.assess(item)
    local t
    for _,s in ipairs(item.streams or {}) do if s.codec_type=='audio' then t=s;break end end
    if not t then
        t=mp.get_property_native('current-tracks/audio') or {}
        t={codec_name=t.codec,sample_rate=t['demux-samplerate'],bit_rate=t['demux-bitrate'],channels=t['demux-channel-count'],channel_layout=t['demux-channels']}
    end
    local codec=(t.codec_name or ''):lower()
    local bits=math.max(tonumber(t.bits_per_raw_sample) or 0,tonumber(t.bits_per_sample) or 0)
    local rate=tonumber(t.sample_rate) or 0
    local bitrate=tonumber(t.bit_rate) or 0
    -- Audio-only container overhead must not promote a 128 kbps stream to HQ.
    -- Only use a file-average fallback when the stream itself has no bitrate.
    if bitrate==0 and item.format and tonumber(item.format.bit_rate) and #((item or {}).streams or {})==1 then bitrate=tonumber(item.format.bit_rate) end
    local lossless=({flac=true,alac=true,ape=true,wavpack=true,tta=true,truehd=true,mlp=true})[codec] or codec:match('^pcm_') or codec:match('^dsd_')
    local label='标准'
    if codec=='av3a' or codec=='avs3da' then label='臻音全景声'
    elseif lossless and rate>=96000 and bits>=24 then label='高清臻音'
    elseif lossless then label='无损'
    elseif bitrate>=192000 then label='极高' end
    return label,{codec=codec,rate=rate,bits=bits,bitrate=bitrate,lossless=not not lossless,
        channels=tonumber(t.channels) or 0,channel_layout=t.channel_layout or ''}
end
return M
