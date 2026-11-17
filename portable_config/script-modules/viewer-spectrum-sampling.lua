-- Resolve temporal coverage before drawing. Every interval has exactly one
-- owner; later tiles are preferred (current resolution after cached fallbacks).
local M={}
function M.segments(tiles,left,right)
    local edges={left,right}
    for _,t in ipairs(tiles) do
        local lo,hi=math.max(left,t.start),math.min(right,t.finish or t.start+t.duration)
        if hi>lo then edges[#edges+1]=lo;edges[#edges+1]=hi end
    end
    table.sort(edges)
    local result={}
    for i=1,#edges-1 do
        local lo,hi=edges[i],edges[i+1]
        if hi>lo then
            local mid=(lo+hi)/2;local owner
            for _,t in ipairs(tiles) do
                if mid>=t.start and mid<(t.finish or t.start+t.duration) then owner=t end
            end
            if owner then
                local prev=result[#result]
                if prev and prev.tile==owner and prev.finish==lo then prev.finish=hi
                else result[#result+1]={tile=owner,start=lo,finish=hi} end
            end
        end
    end
    return result
end
local function integral(tile,time)
    if not tile.energy then
        local prefix={[0]=0};local powers={}
        for i,db in ipairs(tile.levels or {}) do
            powers[i]=db>-math.huge and 10^(db/10) or 0
            prefix[i]=prefix[i-1]+powers[i]
        end
        tile.energy={prefix=prefix,powers=powers,count=#powers}
    end
    local e=tile.energy
    local at=math.max(0,math.min(e.count,(time-tile.start)/tile.level_step))
    local i=math.floor(at)
    return (e.prefix[i]+(at-i)*(e.powers[i+1] or 0))*tile.level_step
end
function M.levels(segments,left,step,width)
    local energy,coverage={},{}
    for _,part in ipairs(segments) do
        local tile=part.tile
        if tile.levels and tile.level_step then
            local first=math.max(0,math.floor((part.start-left)/step))
            local last=math.min(width-1,math.ceil((part.finish-left)/step)-1)
            for x=first,last do
                local lo=math.max(part.start,left+x*step)
                local hi=math.min(part.finish,left+(x+1)*step)
                if hi>lo then
                    energy[x]=(energy[x] or 0)+math.max(0,integral(tile,hi)-integral(tile,lo))
                    coverage[x]=(coverage[x] or 0)+hi-lo
                end
            end
        end
    end
    local values={}
    for x=0,width-1 do
        local power=(energy[x] or 0)/math.max(1e-20,coverage[x] or 0)
        values[x]=power>0 and 10*math.log(power)/math.log(10) or -math.huge
    end
    return values
end
return M
