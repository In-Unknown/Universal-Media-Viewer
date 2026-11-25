-- Command console text has three disjoint regions. Wrapping is cached on each
-- log entry; typing never measures or rebuilds already wrapped log text.
local M={}
local function ends(text)
    local out={0}
    for i=1,#text do
        local nextbyte=text:byte(i+1)
        if not nextbyte or nextbyte<128 or nextbyte>=192 then out[#out+1]=i end
    end
    return out
end
local function fit(text,width,measure,tail)
    local positions=ends(text)
    local lo,hi=0,#positions-1
    while lo<hi do
        local mid=math.ceil((lo+hi)/2)
        local part=tail and text:sub(positions[#positions-mid]+1) or text:sub(1,positions[mid+1])
        if measure(part)<=width then lo=mid else hi=mid-1 end
    end
    return tail and positions[#positions-lo] or positions[lo+1]
end
function M.input(before,after,prompt,width,measure)
    local room=math.max(1,width-measure(prompt..' …')-4)
    local start=measure(before)>room and fit(before,room,measure,true) or 0
    return (start>0 and '…' or '')..before:sub(start+1),after
end
function M.wrap(entry,key,width,measure)
    if entry.wrap_key==key then return entry.wrap_rows end
    local rows={}
    for line in (entry.text:gsub('\r\n','\n'):gsub('\r','\n')..'\n'):gmatch('(.-)\n') do
        line=line:gsub('\t','    ')
        while line~='' and measure(line)>width do
            local finish=fit(line,width,measure,false)
            if finish==0 then finish=ends(line)[2] end
            rows[#rows+1]=line:sub(1,finish);line=line:sub(finish+1)
        end
        rows[#rows+1]=line
    end
    entry.wrap_key,entry.wrap_rows=key,rows
    return rows
end
function M.rows(buffer,offset,limit,key,width,measure)
    local reversed,seen={},0
    for i=#buffer,1,-1 do
        local lines=M.wrap(buffer[i],key,width,measure)
        for j=#lines,1,-1 do
            seen=seen+1
            if seen>offset and #reversed<limit then
                reversed[#reversed+1]={text=lines[j],style=buffer[i].style or ''}
            end
            if seen>offset+limit then break end
        end
        if seen>offset+limit then break end
    end
    if seen>0 and offset>=seen then return M.rows(buffer,math.max(0,seen-1),limit,key,width,measure) end
    local rows={}
    for i=#reversed,1,-1 do rows[#rows+1]=reversed[i] end
    return rows,offset,seen>offset+limit,offset>0
end
function M.draw(ass,rows,x,right,top,bottom,height,style,escape,overflow_top,overflow_bottom)
    for i,row in ipairs(rows) do
        local y=bottom-(#rows-i+1)*height
        local function band(a,b,alpha)
            if b<=a then return end
            ass:new_event();ass:pos(x,y);ass:an(7)
            ass:append(style..row.style..string.format('{\\an7\\q2\\clip(%g,%g,%g,%g)\\alpha&H%02X&}',x,a,right,b,alpha))
            ass:append(escape(row.text))
        end
        local a,b=math.max(top,y),math.min(bottom,y+height)
        local edge=(i==1 and overflow_top) or (i==#rows and overflow_bottom)
        if edge then
            for n=0,15 do
                local t=(n+.5)/16
                local opacity=math.min(1,(i==1 and overflow_top) and t/.3 or 1,
                    (i==#rows and overflow_bottom) and (1-t)/.3 or 1)
                band(a+(b-a)*n/16,a+(b-a)*(n+1)/16,math.floor(255*(1-opacity)))
            end
        else band(a,b,0) end
    end
end
return M
