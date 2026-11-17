-- Ignore service metadata rather than exposing serialized objects as lyrics.
local utils=require 'mp.utils'
local M={}
function M.parse(content)
    local lines,timed={},false
    for raw in (content or ''):gsub('^\239\187\191',''):gmatch('[^\r\n]+') do
        local value=raw:gsub('%[%d+:%d+%.?%d*%]',''):match('^%s*(.-)%s*$')
        local structured=value:match('^[%{%[]%s*"[^"%s]+"%s*:')
        if not structured and value:match('^[%{%[]') then
            structured=type(utils.parse_json(value))=='table'
        end
        if value~='' and not structured then
            local found=false
            for m,s in raw:gmatch('%[(%d+):(%d+%.?%d*)%]') do
                if tonumber(s)<60 then
                    lines[#lines+1]={t=tonumber(m)*60+tonumber(s),text=value,order=#lines+1}
                    found=true;timed=true
                end
            end
            if not found and not raw:match('^%s*%[') then lines[#lines+1]={t=0,text=value,order=#lines+1} end
        end
    end
    if timed then table.sort(lines,function(a,b) return a.t==b.t and a.order<b.order or a.t<b.t end) end
    return lines,timed
end
return M
