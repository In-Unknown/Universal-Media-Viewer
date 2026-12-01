-- Preserve three independent anchors. Priority controls admission, not alignment.
local M={}
local priority={'play_pause','vol_ctrl','playlist_next','playlist_prev','fullscreen','info','speed'}
local left={'playlist','audio_track','sub_track','vol_ctrl'}
local right={'fullscreen','info','ontop','screenshot','file_loop','speed','download','cache_info'}
local before={'jump_backward','chapter_prev','playlist_prev'}
local after={'jump_forward','chapter_next','playlist_next'}
local extras={'playlist','audio_track','sub_track','jump_backward','jump_forward','file_loop','screenshot','ontop','chapter_prev','chapter_next','download','cache_info'}
-- Place controls from the right. Wide labels grow leftward, with at least
-- eight units between adjacent hitboxes, so a stationary wheel stays on them.
function M.right_slot(cursor,pitch,width)
    local slot=math.max(pitch,width+8)
    return cursor-(slot-pitch)/2,cursor-slot
end
function M.fit(width,available)
    local chosen={play_pause=available.play_pause}
    local function place(set)
        local positions={play_pause=width/2}
        local function edge(order,start,step)
            local x=start
            for _,name in ipairs(order) do if set[name] then positions[name]=x;x=x+step end end
        end
        edge(left,37,45)
        local cursor=width-37
        for _,name in ipairs(right) do
            if set[name] then positions[name],cursor=M.right_slot(cursor,45,set[name]) end
        end
        edge(before,width/2-60,-60);edge(after,width/2+60,60)
        return positions
    end
    local function fits(set)
        local boxes={};local positions=place(set)
        for name,w in pairs(set) do
            if w then
                local x=positions[name]
                if not x or x-w/2<8 or x+w/2>width-8 then return false end
                boxes[#boxes+1]={x-w/2,x+w/2}
            end
        end
        table.sort(boxes,function(a,b) return a[1]<b[1] end)
        for i=2,#boxes do if boxes[i][1]<boxes[i-1][2]+8 then return false end end
        return true
    end
    for i=2,#priority do
        local name=priority[i]
        if available[name] then
            chosen[name]=available[name]
            if not fits(chosen) then chosen[name]=nil;break end
        end
    end
    local full={};for name,w in pairs(chosen) do full[name]=w end
    for _,name in ipairs(extras) do full[name]=available[name] end
    if fits(full) then chosen=full end
    return chosen,place(chosen)
end
return M
