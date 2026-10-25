-- File quality is a compact anchored panel, independent of the file-info drawer.
local M={opened=false,progress=0,bounds=nil,anchor=nil,facts={},label='标准'}
function M.toggle() M.opened=not M.opened end
function M.close() M.opened=false end
function M.reset() M.opened=false;M.progress=0;M.bounds=nil end
function M.update(dt)
    local before=M.progress
    M.progress=math.max(0,math.min(1,M.progress+(M.opened and 1 or -1)*dt/.18))
    return before~=M.progress
end
function M.place(w,base,s,anchor)
    M.anchor=anchor or M.anchor
    if M.progress<=0 or not M.anchor then M.bounds=nil;return end
    local pw,ph=math.min(324*s,w-24*s),230*s
    local eased=M.progress*M.progress*(3-2*M.progress)
    M.bounds={x=math.max(12*s,math.min(w-pw-12*s,M.anchor.x+M.anchor.w/2-pw/2)),
        y=base-12*s-ph*eased,w=pw,h=ph,clip_bottom=base-12*s}
end
function M.draw(a,s,api)
    local p=M.bounds;if not p then return end
    local rect,text=api.rect,api.text;local start=#a.text
    rect(a,p.x-2*s,p.y+3*s,p.w+4*s,p.h+2*s,'111111',180,10*s)
    rect(a,p.x,p.y,p.w,p.h,'FFFFFF',0,9*s)
    text(a,p.x+20*s,p.y+26*s,19*s,'当前歌曲音质','50463B')
    text(a,p.x+p.w-20*s,p.y+26*s,16*s,M.label,'686158',6)
    rect(a,p.x+20*s,p.y+49*s,p.w-40*s,s,'EAEAEA')
    local f=M.facts
    local rate=f.rate>0 and string.format('%g kHz',f.rate/1000) or '未标注'
    local bits=f.bits>0 and (f.bits..' bit') or '未标注'
    local bitrate=f.bitrate>0 and string.format('%g kbps',math.floor(f.bitrate/1000+.5)) or '未标注'
    local channels=f.channels>0 and (f.channels..' 声道') or '未标注'
    local rows={{'采样率',rate},{'位深',bits},{'码率',bitrate},{'声道',channels}}
    for i,row in ipairs(rows) do
        local x=p.x+(20+((i-1)%2)*(p.w/s-40)/2)*s;local y=p.y+(75+math.floor((i-1)/2)*62)*s
        text(a,x,y,12*s,row[1],'A49B91');text(a,x,y+23*s,19*s,row[2],'594C3F')
    end
    local codec=f.codec~='' and f.codec:upper() or '未标注编码'
    local suffix=f.lossless and '无损编码' or '有损编码'
    text(a,p.x+20*s,p.y+207*s,12*s,codec..' · '..suffix,'998E82')
    local clip=string.format('{\\clip(%g,%g,%g,%g)',p.x-4*s,0,p.x+p.w+4*s,p.clip_bottom)
    a.text=a.text:sub(1,start)..a.text:sub(start+1):gsub('{',function() return clip end)
    api.add('quality-panel',p.x,math.max(0,p.y),p.w,math.max(0,p.clip_bottom-p.y))
end
return M
