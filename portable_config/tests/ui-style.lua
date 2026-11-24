-- Cached contours must retain exact ASS bytes, including event separators.
local assdraw=require 'mp.assdraw'
local file=mp.find_config_file('script-modules/viewer-style.lua')
local shared=assert(loadfile(file))()
local function draw(style,s,x,y,position,prefix)
    local a=assdraw.ass_new();a:append(prefix)
    style.scroll(a,{x=x,y=y,w=340*s,h=500*s},position,1000,s)
    return a.text
end
local ok,err=pcall(function()
    local count=0
    for round=1,2 do
        for _,s in ipairs({1,1.25,2}) do
            for _,position in ipairs({0,10,400,1000}) do
                for _,prefix in ipairs({'','{\\pos(0,0)}prefix'}) do
                    local fresh=assert(loadfile(file))()
                    local expected=draw(fresh,s,13.5,27.25,position,prefix)
                    assert(draw(shared,s,13.5,27.25,position,prefix)==expected,'cold/evicted contour mismatch')
                    assert(draw(shared,s,13.5,27.25,position,prefix)==expected,'cached contour mismatch')
                    draw(shared,s,14.5,28.25,position,prefix)
                    assert(draw(shared,s,13.5,27.25,position,prefix)==expected,'translated contour polluted cache')
                    count=count+1
                end
            end
        end
    end
    print('PASS '..count..' exact contour cache comparisons')
end)
if not ok then require('mp.msg').error(err) end
mp.add_timeout(.1,function() mp.commandv('quit',ok and 0 or 1) end)
