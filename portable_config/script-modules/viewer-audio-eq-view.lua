-- Light modal matches the supplied reference; only DSP lives in audio-eq.lua.
return function(eq)
local M={scroll=0,dropdown=nil,bounds=nil,maxscroll=0}
function M.adjust(b,x,y)
    local v=b.vertical and (1-(y-b.y)/b.h) or (x-b.x)/b.w
    v=math.max(0,math.min(1,v))
    eq.set(b.kind,b.minimum+v*(b.maximum-b.minimum),b.index)
end
function M.draw(a,w,h,scale,api)
    local rect,text,circle,add=api.rect,api.text,api.circle,api.add
    local s=math.min(scale,w/720);local pw=math.min(680*s,w-24*s)
    local ph=math.min(620*s,h-40*s);local x,y=(w-pw)/2,(h-ph)/2
    M.bounds={x=x,y=y,w=pw,h=ph};local p=M.bounds
    rect(a,0,0,w,h,'000000',140)
    api.style.shadow(a,x,y,pw,ph,9*s,s,.25)
    rect(a,x,y,pw,ph,'FAF8F6',0,9*s)
    add('eq-shell',x,y,pw,ph)
    rect(a,x,y+48*s,pw,s,'EAE8E5',140)
    local close_state=api.state(add('eq-close',x+pw-48*s,y,48*s,48*s,api.close))
    api.icon(a,x+pw-25*s,y+24*s,20*s,'close',close_state=='hover' and '45321F' or close_state=='pressed' and '251200' or '75624F')
    local clip={x=x+12*s,y=y+48*s,w=pw-24*s,h=ph-60*s}
    local start=#a.text
    local cy=clip.y+24*s-M.scroll
    local function control(name,xx,yy,ww,hh,fn,data)
        local top=math.max(yy,clip.y);local bottom=math.min(yy+hh,clip.y+clip.h)
        if bottom>top then return add(name,xx,top,ww,bottom-top,fn,data) end
    end
    local function pill(name,xx,yy,ww,value,fn,dropdown)
        local b=control(name,xx,yy,ww,34*s,fn)
        local v=api.state(b)
        rect(a,xx,yy,ww,34*s,'E8E5E1',0,17*s)
        rect(a,xx+s,yy+s,ww-2*s,32*s,v=='pressed' and 'DDD8D1' or v=='hover' and 'EBE7E2' or dropdown and 'F4F1EE' or 'FAF8F6',0,16*s)
        if dropdown then
            text(a,xx+16*s,yy+17*s,18*s,value,'5A4D3D')
            text(a,xx+ww-17*s,yy+16*s,16*s,'⌄','5A4D3D',5)
        else text(a,xx+ww/2,yy+17*s,17*s,value,v=='default' and '867A6B' or '5A4D3D',5) end
    end
    text(a,x+28*s,cy+17*s,17*s,'均衡器','5A4D3D')
    local preset_anchor={x=x+105*s,y=cy,w=160*s,h=34*s}
    pill('eq-dropdown',preset_anchor.x,cy,preset_anchor.w,eq.preset,function() if M.dropdown=='preset' then M.dropdown=nil else M.dropdown='preset' end end,true)
    pill('eq-save',x+278*s,cy,84*s,'保存',function() api.toast(eq.save() and '已保存均衡器设置' or '保存失败') end)
    local st=cy+65*s;local sh=238*s
    text(a,x+29*s,st+8*s,14*s,'+12dB','9D9287')
    text(a,x+40*s,st+sh/2,14*s,'0dB','9D9287')
    text(a,x+29*s,st+sh-4*s,14*s,'-12dB','9D9287')
    local left,right=x+123*s,x+pw-44*s
    for i,label in ipairs(eq.labels) do
        local sx=left+(i-1)*(right-left)/9
        local vy=st+sh*(12-eq.bands[i])/24
        rect(a,sx-3*s,st,6*s,sh,'E5E2DE',0,3*s)
        rect(a,sx-3*s,vy,6*s,st+sh-vy,'4141FF',0,3*s)
        text(a,sx,st+sh+26*s,14*s,label,'998D80',5)
        local data={kind='band',index=i,x=sx-12*s,y=st,w=24*s,h=sh,vertical=true,minimum=-12,maximum=12}
        local b=control('eq-slider',sx-14*s,st-9*s,28*s,sh+18*s,nil,data)
        api.thumb(a,b,sx,vy,9*s,s,true)
    end
    local enh=st+sh+68*s
    text(a,x+28*s,enh+17*s,15*s,'增强音效','9D9287')
    pill('eq-reset',x+109*s,enh,84*s,'重置',eq.reset)
    local controls={{'低音','bass',-12,12},{'高音','treble',-12,12},{'环绕深度','depth',0,100},{'环绕强度','intensity',0,100}}
    for i,c in ipairs(controls) do
        local col=(i-1)%2;local row=math.floor((i-1)/2)
        local sx=x+(50+col*340)*s;local sy=enh+(75+106*row)*s;local sw=232*s
        local fraction=(eq[c[2]]-c[3])/(c[4]-c[3]);local thumb=sx+sw*fraction
        text(a,sx-16*s,sy,14*s,'−','9D9287',5);text(a,sx+sw+17*s,sy,14*s,'+','9D9287',5)
        rect(a,sx,sy-3*s,sw,6*s,'E5E2DE',0,3*s);rect(a,sx,sy-3*s,sw*fraction,6*s,'4141FF',0,3*s)
        text(a,sx+sw/2,sy+36*s,15*s,c[1],'9D9287',5)
        local b=control('eq-slider',sx-8*s,sy-14*s,sw+16*s,28*s,nil,{kind=c[2],x=sx,y=sy-12*s,w=sw,h=24*s,minimum=c[3],maximum=c[4]})
        api.thumb(a,b,thumb,sy,9*s,s,true)
    end
    local ey=enh+280*s
    text(a,x+28*s,ey+17*s,17*s,'环境音效','5A4D3D')
    local env_anchor={x=x+118*s,y=ey,w=160*s,h=34*s}
    pill('eq-dropdown',env_anchor.x,ey,env_anchor.w,eq.environment,function() if M.dropdown=='environment' then M.dropdown=nil else M.dropdown='environment' end end,true)
    M.maxscroll=math.max(0,ey+58*s-(clip.y-M.scroll)-clip.h)
    M.scroll=math.max(0,math.min(M.scroll,M.maxscroll))
    local contents=a.text:sub(start+1)
    local tag=string.format('{\\clip(%g,%g,%g,%g)',clip.x,clip.y,clip.x+clip.w,clip.y+clip.h)
    contents=contents:gsub('{',function() return tag end)
    a.text=a.text:sub(1,start)..contents
    api.style.scroll(a,clip,M.scroll,M.maxscroll,s)
    if M.maxscroll>0 then
        local th=math.max(38*s,clip.h*clip.h/(clip.h+M.maxscroll))
        rect(a,x+pw-10*s,clip.y+(clip.h-th)*M.scroll/M.maxscroll,6*s,th,'E5E2DE',0,3*s)
    end
    if M.dropdown then
        local preset=M.dropdown=='preset';local anchor=preset and preset_anchor or env_anchor
        local entries=preset and eq.presets or eq.environments
        local dh=#entries*42*s+12*s
        local dy=anchor.y-dh-5*s
        if dy<clip.y then dy=math.min(y+ph-dh-12*s,anchor.y+anchor.h+5*s) end
        local dx=anchor.x
        api.style.shadow(a,dx,dy,anchor.w,dh,9*s,s,.22)
        rect(a,dx,dy,anchor.w,dh,'FFFFFF',0,9*s)
        for i,v in ipairs(entries) do
            local value=preset and v[1] or v;local ry=dy+6*s+(i-1)*42*s
            local selected=(preset and eq.preset or eq.environment)==value
            local b=add('eq-choice',dx,ry,anchor.w,42*s,function()
                if preset then eq.choose(i) else eq.environment=value;eq.schedule() end
                M.dropdown=nil
            end)
            local v=api.state(b)
            if v~='default' then rect(a,dx+6*s,ry,anchor.w-12*s,42*s,v=='pressed' and 'E7E3DE' or 'F4F3F2',0,4*s) end
            if selected then text(a,dx+12*s,ry+21*s,13*s,'✓','4141FF',5) end
            text(a,dx+26*s,ry+21*s,18*s,value,v=='hover' and '5A4D3D' or '8C7C6C')
        end
    end
end
return M
end
