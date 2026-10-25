-- Bounded header reads; absent resolution/bit depth stays absent.
local M={}
function M.read(path)
    local result={}
    local f=io.open(path,'rb')
    if not f then return result end
    local data=f:read(2*1024*1024) or ''; f:close()
    local function be(p,n)
        if p<1 or p+n-1>#data then return nil end
        local v=0
        for i=p,p+n-1 do v=v*256+data:byte(i) end
        return v
    end
    if data:sub(1,8)=='\137PNG\13\10\26\10' then
        local p=9
        while p+11<=#data do
            local n=be(p,4);local tag=data:sub(p+4,p+7)
            if not n or p+11+n>#data then break end
            if tag=='IHDR' and n==13 then
                result.width=be(p+8,4);result.height=be(p+12,4)
                local channels=({[0]=1,[2]=3,[3]=1,[4]=2,[6]=4})[data:byte(p+17)]
                if channels then result.bits=data:byte(p+16)*channels end
            elseif tag=='pHYs' and n==9 and data:byte(p+16)==1 then
                result.dpi=math.floor(be(p+8,4)*.0254+.5)
            elseif tag=='IDAT' then break end
            p=p+n+12
        end
    elseif data:sub(1,2)=='\255\216' then
        local p=3
        while p+3<=#data do
            if data:byte(p)~=255 then break end
            local marker=data:byte(p+1)
            if marker==218 or marker==217 then break end
            if marker==255 then p=p+1 else
                local n=be(p+2,2)
                if not n or n<2 or p+n+1>#data then break end
                if marker==224 and data:sub(p+4,p+8)=='JFIF\0' and n>=16 then
                    local unit=data:byte(p+11)
                    if unit==1 or unit==2 then result.dpi=math.floor(be(p+12,2)*(unit==2 and 2.54 or 1)+.5) end
                elseif (marker>=192 and marker<=195) and n>=8 then
                    result.height=be(p+5,2);result.width=be(p+7,2)
                    result.bits=data:byte(p+4)*data:byte(p+9)
                end
                p=p+n+2
            end
        end
    end
    return result
end
return M
