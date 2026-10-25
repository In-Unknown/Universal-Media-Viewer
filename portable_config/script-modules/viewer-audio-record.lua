-- Audio-only turntable: scale-independent vectors and reversible arm motion.
local M={angle=-.61,from=-.61,target=-.61,started=0,duration=.48,moving=false}
local cached_key,cached_ring
function M.reset(paused,now)
    M.angle=paused and -.61 or 0;M.from=M.angle;M.target=M.angle
    M.started=now;M.moving=false
end
function M.update(paused,now)
    if M.moving then
        local t=math.min(1,(now-M.started)/M.duration)
        M.angle=M.from+(M.target-M.from)*t*t*(3-2*t)
        M.moving=t<1
    end
    local target=paused and -.61 or 0
    if target~=M.target then
        M.from=M.angle;M.target=target;M.started=now;M.moving=true
    end
    return M.moving
end
function M.draw(a,cx,cy,r,s,helpers)
    local circle,stroke=helpers.circle,helpers.stroke
    local cover=r*.66
    local key=table.concat({cx,cy,r,s},':')
    if key~=cached_key then
        local start=#a.text
        circle(a,cx,cy,r+15*s,'646464',180,r+14*s)
        circle(a,cx,cy,r+14*s,'373737',90,cover)
        circle(a,cx,cy,r,'080808',0,cover)
        -- Gloss follows the pressing grooves, generated at display resolution.
        -- Cache the vector paths, so playback never regenerates the rings.
        local bands=math.max(16,math.floor((r-cover)/(4*s)))
        local outer,inner=r,cover
        for j=0,159 do
                local t0=j*math.pi/80;local t1=(j+1)*math.pi/80+.002
                local gloss=math.max(0,math.cos((t0+t1)/2-.30))^10
                    +.7*math.max(0,math.cos((t0+t1)/2-math.pi-.30))^10
                local v=math.floor(8+22*gloss)
                local c=string.format('%02X%02X%02X',v,v,v)
                a:new_event();a:pos(0,0);a:an(7)
                a:append('{\\bord0\\shad0\\1c&H'..c..'&}')
                a:draw_start()
                a:move_to(cx+outer*math.cos(t0),cy+outer*math.sin(t0))
                a:line_to(cx+outer*math.cos(t1),cy+outer*math.sin(t1))
                a:line_to(cx+inner*math.cos(t1),cy+inner*math.sin(t1))
                a:line_to(cx+inner*math.cos(t0),cy+inner*math.sin(t0));a:draw_stop()
        end
        for b=0,bands-1 do
            local outer=r-b*(r-cover)/bands
            circle(a,cx,cy,outer-.8*s,'282828',170,outer-1.5*s)
        end
        cached_key=key;cached_ring=a.text:sub(start+1)
    else a:append(cached_ring) end
end
function M.arm(a,cx,cy,r,s,helpers)
    local circle,stroke=helpers.circle,helpers.stroke
    local ax,ay=cx,cy-r*1.53
    local co,si=math.cos(M.angle),math.sin(M.angle)
    local function point(x,y) return {ax+r*(x*co-y*si),ay+r*(x*si+y*co)} end
    local arm={}
    for i=0,22 do
        local t=i/22;local u=1-t
        arm[#arm+1]=point(3*u*u*t*.035+3*u*t*t*.075+t^3*.16,
            u^3*.02+3*u*u*t*.25+3*u*t*t*.50+t^3*.57)
    end
    local tip=point(.55,.91);arm[#arm+1]=tip
    stroke(a,arm,r*.030,'EEEEEE')
    local before=arm[#arm-1];local dx,dy=tip[1]-before[1],tip[2]-before[2]
    local len=math.sqrt(dx*dx+dy*dy);local ux,uy=dx/len,dy/len;local nx,ny=-uy,ux
    local function segment(lo,hi,width,c)
        stroke(a,{{tip[1]+ux*r*lo,tip[2]+uy*r*lo},{tip[1]+ux*r*hi,tip[2]+uy*r*hi}},r*width,c)
    end
    segment(-.17,-.025,.060,'F5F5F5')
    a:new_event();a:pos(0,0);a:an(7);a:append('{\\bord0\\shad0\\1c&HFAFAFA&}');a:draw_start()
    local corners={{-.046,-.031},{-.036,-.041},{.036,-.041},{.046,-.031},{.046,.031},{.036,.041},{-.036,.041},{-.046,.031}}
    for i,p in ipairs(corners) do
        local x,y=tip[1]+r*(ux*p[1]+nx*p[2]),tip[2]+r*(uy*p[1]+ny*p[2])
        if i==1 then a:move_to(x,y) else a:line_to(x,y) end
    end
    a:draw_stop()
    for _,offset in ipairs({-.020,.020}) do
        stroke(a,{{tip[1]-ux*r*.025+nx*r*offset,tip[2]-uy*r*.025+ny*r*offset},
            {tip[1]+ux*r*.025+nx*r*offset,tip[2]+uy*r*.025+ny*r*offset}},r*.006,'DDDDDD')
    end
    circle(a,ax,ay,r*.092,'3C3C3C',90)
    circle(a,ax,ay,r*.050,'FAFAFA');circle(a,ax,ay,r*.020,'CCCCCC')
    return {x=ax,y=ay,tip_x=tip[1],tip_y=tip[2],angle=M.angle,moving=M.moving}
end
return M
