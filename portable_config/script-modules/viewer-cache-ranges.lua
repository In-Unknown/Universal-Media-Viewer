-- Display availability includes the active forward buffer and packets already
-- handed to decoders. seekable-ranges alone is keyframe-based and can be empty
-- with no backward cache; reader-pts is not the presented playback position.
local M={}
local function finite(n) return type(n)=='number' and n==n and n>-math.huge and n<math.huge end
function M.build(cache,duration,playback,seeking)
    if not finite(duration) or duration<=0 then return {} end
    cache=cache or {};local ranges={}
    local function add(first,last)
        if not finite(first) or not finite(last) then return end
        first=math.max(0,first);last=math.min(duration,last)
        if last>first then ranges[#ranges+1]={start=first,['end']=last} end
    end
    for _,r in ipairs(cache['seekable-ranges'] or {}) do add(r.start,r['end']) end
    local ahead,last=cache['cache-duration'],cache['cache-end']
    if finite(ahead) and ahead>0 and finite(last) then
        local reader=cache['reader-pts'];if not finite(reader) then reader=last-ahead end
        local first=reader
        -- Only extend the active forward range, never unrelated cached islands.
        -- During a seek, decoder queues are being flushed and cannot prove that
        -- the interval from the new playhead to the old reader is available.
        if not seeking and finite(playback) and playback<=reader and reader<=last then first=playback end
        add(first,last)
    end
    table.sort(ranges,function(a,b) return a.start<b.start end)
    local merged={}
    for _,r in ipairs(ranges) do
        local tail=merged[#merged]
        if tail and r.start<=tail['end'] then tail['end']=math.max(tail['end'],r['end'])
        else merged[#merged+1]=r end
    end
    return merged
end
return M
