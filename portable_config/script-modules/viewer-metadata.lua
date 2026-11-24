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
    local function orientation(value)
        return ({[1]=0,[3]=180,[6]=90,[8]=270})[value]
    end
    if data:sub(1,4)=='8BPS' and #data>=26 then
        result.height=be(15,4);result.width=be(19,4)
        result.bits=be(13,2)*be(23,2)
    elseif data:sub(1,2)=='II' or data:sub(1,2)=='MM' then
        local little=data:sub(1,2)=='II'
        local function number(s,p,n)
            if not s or p<1 or p+n-1>#s then return nil end
            local v=0
            for i=0,n-1 do v=v*256+s:byte(p+(little and n-1-i or i)) end
            return v<=9007199254740991 and v or nil
        end
        local version=number(data,3,2)
        local big=version==43
        if version==42 or big then
            local offset=number(data,big and 9 or 5,big and 8 or 4)
            local input=io.open(path,'rb')
            if input and offset and input:seek('set',offset) then
                local n=number(input:read(big and 8 or 2),1,big and 8 or 2)
                if n and n<=4096 then
                    local stride=big and 20 or 12
                    local entries=input:read(n*stride)
                    for i=0,n-1 do
                        local p=i*stride+1
                        local tag,kind=number(entries,p,2),number(entries,p+2,2)
                        local count=number(entries,p+4,big and 8 or 4)
                        if (tag==256 or tag==257) and count==1 and (kind==3 or kind==4 or (big and kind==16)) then
                            local value=number(entries,p+(big and 12 or 8),kind==3 and 2 or (kind==16 and 8 or 4))
                            result[tag==256 and 'width' or 'height']=value
                        end
                    end
                end
            end
            if input then input:close() end
        end
    elseif data:sub(1,8)=='\137PNG\13\10\26\10' then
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
                elseif marker==225 and data:sub(p+4,p+9)=='Exif\0\0' then
                    local base,limit=p+10,math.min(#data,p+n+1)
                    local little=data:sub(base,base+1)=='II'
                    local function exif(at,bytes)
                        if at<base or at+bytes-1>limit then return nil end
                        local value=0
                        for i=0,bytes-1 do value=value*256+data:byte(at+(little and bytes-1-i or i)) end
                        return value
                    end
                    if (little or data:sub(base,base+1)=='MM') and exif(base+2,2)==42 then
                        local offset=exif(base+4,4)
                        local count=offset and exif(base+offset,2)
                        if count and count<=4096 then
                            for i=0,count-1 do
                                local at=base+offset+2+i*12
                                if exif(at,2)==274 and exif(at+2,2)==3 and exif(at+4,4)==1 then
                                    result.rotate=orientation(exif(at+8,2));break
                                end
                            end
                        end
                    end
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
