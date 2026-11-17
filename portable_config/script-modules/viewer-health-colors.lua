local M={data={runs={}}}
local bit=require 'bit'
function M.color(value)
    local r,g,b,a=255,210,0,255
    if value<1/3 then a=math.floor(value*3*255+.5)
    elseif value<2/3 then g=math.floor(210*(2-value*3)+.5)
    else
        -- Continue from red to the severe-damage marker #DF00FF.
        local t=value*3-2
        r=math.floor(255-32*t+.5);g=0;b=math.floor(255*t+.5)
    end
    return string.format('#%02X%02X%02X',r,g,b),255-a
end
function M.describe(fraction)
    local data=M.data
    for _,run in ipairs(data.runs or {}) do
        if fraction>=run[1] and fraction<=run[2] then
            local flags=run[4] or 0;local reasons={}
            for _,v in ipairs({{1,'位流无效'},{2,'参考帧缺失'},{4,'解码器已使用错误掩蔽'},{8,'部分切片解码失败'},{16,'数据包损坏'},{32,'解码失败，未能输出此帧'},{64,'画面被解码器标记为损坏'},{128,'该时间段缺少视频帧（帧时间戳与持续时长之间存在空洞）'}}) do
                if bit.band(flags,v[1])~=0 then reasons[#reasons+1]=v[2] end
            end
            return #reasons>0 and table.concat(reasons,'；') or '解码异常（未提供细分标志）'
        end
    end
    return ''
end
function M.unchecked(first,last)
    local out={};local cursor=first
    for _,r in ipairs(M.data.coverage or {}) do
        if r[2]>cursor and r[1]<last then
            if r[1]>cursor then out[#out+1]={cursor,math.min(last,r[1])} end
            cursor=math.max(cursor,r[2])
        end
    end
    if cursor<last then out[#out+1]={cursor,last} end
    return out
end
return M
