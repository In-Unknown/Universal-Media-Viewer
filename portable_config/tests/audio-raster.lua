-- Pixel oracle for the old progress raster; synthetic colors/geometry only.
local ffi=require 'ffi'
local original=mp.commandv
local result
mp.commandv=function(name,...)
    local a={...}
    if name=='overlay-add' then
        result={w=a[7],h=a[8],data=ffi.string(ffi.cast('uint8_t*',tonumber(a[4]:sub(2))),a[7]*a[8]*4)}
    elseif name~='overlay-remove' then return original(name,...) end
end
local art=assert(loadfile(mp.find_config_file('script-modules/viewer-audio-art.lua')))()
local function reference(w,base,thickness,fraction,accent,scale,interactive,pressed)
    local h=math.ceil(16*scale);local y=math.floor(base-h/2);local fill=w*fraction
    local radius=interactive and (pressed and 6.5 or 5.5)*scale or 0
    local bytes=ffi.new('uint8_t[?]',w*h*4)
    for yy=0,h-1 do for xx=0,w-1 do
        local k=(yy*w+xx)*4;local py=y+yy
        local coverage=math.max(0,math.min(py+1,base+thickness/2)-math.max(py,base-thickness/2))
        if coverage>0 then
            local completed=math.max(0,math.min(1,fill-xx))
            local t=fill>0 and math.min(1,(xx+.5)/fill) or 0
            for c=0,2 do
                local v=accent[3-c]
                bytes[k+c]=math.floor((v*.20*(1-completed)+(v*(.42+.58*t)+8)*completed)*coverage+.5)
            end
            bytes[k+3]=math.floor(255*coverage+.5)
        end
        if radius>0 and math.abs(xx-fill)<radius+1 then
            local d=math.sqrt((xx+.5-fill)^2+(py+.5-base)^2)
            local a=math.max(0,math.min(1,radius+.5-d))
            if a>0 then
                for c=0,2 do bytes[k+c]=math.floor(255*a+bytes[k+c]*(1-a)+.5) end
                bytes[k+3]=math.floor(255*a+bytes[k+3]*(1-a)+.5)
            end
        end
    end end
    return ffi.string(bytes,w*h*4)
end
local tested=false
mp.register_event('playback-restart',function()
if tested then return end
tested=true
local ok,err=pcall(function()
    local count=0
    for _,scale in ipairs({1,1.25,2}) do
        for _,fraction in ipairs({0,.001,.23456,.999,1}) do
            for _,state in ipairs({0,1,2}) do
                local args={421,143.25,state==0 and 3.5*scale or 5*scale,fraction,{146,104,185},scale,state>0,state==2}
                art.progress(unpack(args))
                assert(result.data==reference(unpack(args)),'progress pixels changed')
                count=count+1
            end
        end
    end
    local fixture=mp.find_config_file('cache/runtime/ui-scrolling/photo.png')
    assert(fixture,'synthetic photo fixture is required')
    for _,badge in ipairs({'none','play','pause'}) do
        local mark=badge~='none' and badge or nil
        art.draw(48,fixture,0,0,80,80,0,false,nil,nil,nil,mark)
        local expected=result.data
        for _,id in ipairs({51,52}) do
            art.begin_playlist(0,0,80,80)
            art.draw(id,fixture,0,0,80,80,0,false,nil,nil,nil,mark)
            art.end_playlist()
            assert(result.data==expected,'atlas/cache changed thumbnail pixels')
        end
        art.begin_playlist(0,0,60,50)
        art.draw(53,fixture,-10,-20,80,80,0,false,nil,nil,nil,mark)
        art.end_playlist()
        local rows={}
        for y=20,69 do rows[#rows+1]=expected:sub((y*80+10)*4+1,(y*80+70)*4) end
        assert(result.data==table.concat(rows),'atlas clipping changed pixels')
        for _,edges in ipairs({{false,false},{true,false},{false,true},{true,true}}) do
            art.begin_playlist(0,0,80,80)
            art.draw(51,fixture,0,0,80,80,0,false,nil,nil,nil,mark)
            art.end_playlist({top=edges[1],bottom=edges[2],depth=16})
            local shaded=result.data
            assert(shaded:sub(32*80*4+1,48*80*4)==expected:sub(32*80*4+1,48*80*4),'edge cue changed interior')
            for y=0,79 do for x=0,79 do
                local at=(y*80+x)*4
                assert(shaded:byte(at+4)==expected:byte(at+4),'shadow changed coverage')
                for c=1,3 do assert(shaded:byte(at+c)<=expected:byte(at+c),'shadow brightened artwork') end
            end end
            if not edges[1] then assert(shaded:sub(1,80*4)==expected:sub(1,80*4),'top cue remained at start') end
            if not edges[2] then assert(shaded:sub(79*80*4+1)==expected:sub(79*80*4+1),'bottom cue remained at end') end
            if edges[1] then assert(shaded:sub(1,80*4)~=expected:sub(1,80*4),'top artwork cue missing') end
            if edges[2] then assert(shaded:sub(79*80*4+1)~=expected:sub(79*80*4+1),'bottom artwork cue missing') end
        end
    end
    print('PASS thumbnail reuse, badges, clipped atlas and four overflow edge states')
    local old_async=mp.command_native_async;local pending={}
    mp.command_native_async=function(args,done) pending[#pending+1]={args=args,done=done} end
    local d=mp.get_property_native('osd-dimensions')
    art.begin_update(d.w,d.h);art.progress(421,143.25,7,.2,{146,104,185},2,false,false);art.end_update()
    local args=pending[1].args;local pointer=ffi.cast('uint8_t*',tonumber(args[5]:sub(2)))
    local before=ffi.string(pointer,args[8]*args[9]*4)
    art.begin_update(d.w,d.h);art.progress(421,143.25,7,.8,{50,100,200},2,false,false);art.end_update()
    assert(not art.ready(),'in-flight frame queue must be bounded')
    assert(ffi.string(pointer,args[8]*args[9]*4)==before,'queued upload memory was overwritten')
    for _,entry in ipairs(pending) do entry.done(true,{}) end
    assert(art.ready(),'completed uploads must release queue slots')
    mp.command_native_async=old_async
    print('PASS '..count..' progress raster comparisons, exact RGBA equality')
    print('PASS immutable asynchronous frame buffers and bounded queue')
end)
mp.commandv=original
if not ok then require('mp.msg').error(err) end
mp.add_timeout(.1,function() mp.commandv('quit',ok and 0 or 1) end)
end)
