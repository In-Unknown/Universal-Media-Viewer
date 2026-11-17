-- Read the native renderer output before upload: exact colors and split glyphs.
local real,ffi=mp,require 'ffi'
local base=real.get_property('working-directory')..'/portable_config/'
local pixels,width,height
local fake=setmetatable({},{__index=real})
fake.find_config_file=function(name) return base..name end
fake.commandv=function(...)
    local a={...}
    if a[1]=='overlay-add' and a[2]==45 then
        width,height=a[8],a[9]
        local ptr=ffi.cast('const char *',ffi.cast('uintptr_t',tonumber(a[5]:sub(2))))
        pixels=ffi.string(ptr,width*height*4)
    end
end
_G.mp=fake
local ok,err=xpcall(function()
    local art=assert(loadfile(base..'script-modules/viewer-audio-art.lua'))()
    local b={x=0,y=0,w=480,h=240,s=1}
    local function rgb(data,x,y)
        local at=(y*width+x)*4+1;local blue,green,red=data:byte(at,at+2)
        return red,green,blue
    end
    local function render(levels,revision)
        local tiles=levels and {{path=base..'cache/spectrum-refinement/blue.png',start=0,duration=30,level_step=30/480,levels=levels}} or {}
        art.spectrum(tiles,15,b,revision,15,48000);return pixels
    end
    local empty=render(nil,0)
    local full={};for i=1,480 do full[i]=0 end
    local solid=render(full,1)
    local sh=132;local top=136;local lh=104
    local r,g,blue=rgb(solid,400,top);assert(r==226 and g==84 and blue==224,'Gradient top must be E254E0')
    r,g,blue=rgb(solid,400,239);assert(r==252 and g==233 and blue==148,'Gradient bottom must be FCE994')
    local split={};for i=1,480 do split[i]=-90+90*12/lh end
    local divided=render(split,2)
    local labels=assert(loadfile(base..'script-modules/viewer-spectrum-labels.lua'))()
    assert(labels.ink(55,0,85)==255 and labels.ink(10,20,80)==255,'Dark chromatic backgrounds require white ink')
    assert(labels.ink(226,84,224)==0 and labels.ink(252,233,148)==0,'Bright fills require black ink')
    local black,white=0,0
    for y=top+2,top+27 do for x=4,100 do
        local rr,gg,bb=rgb(empty,x,y)
        if rr==255 and gg==255 and bb==255 then
            local a,c,d=rgb(divided,x,y)
            if y<top+12 then assert(a==0 and c==0 and d==0,'Filled part of glyph must be black');black=black+1
            else assert(a==255 and c==255 and d==255,'Unfilled part of glyph must be white');white=white+1 end
        end
    end end
    assert(black>5 and white>5,'Fixture must cut through actual glyph strokes')
    -- Fine silence must replace an older loud coarse RMS block completely.
    local fine={};for i=1,960 do fine[i]=-math.huge end
    art.spectrum({
        {path=base..'cache/spectrum-refinement/blue.png',start=0,duration=30,level_step=30/480,levels=full},
        {path=base..'cache/spectrum-refinement/blue.png',start=0,duration=30,level_step=30/960,levels=fine},
    },15,b,3,15,48000)
    for y=top+40,239 do for x=300,470 do
        local a,c,d=rgb(pixels,x,y);local e,f,h=rgb(empty,x,y)
        assert(a==e and c==f and d==h,'Coarse RMS leaked through finer silence')
    end end
    -- The same physical diagonal phase crosses the boundary between both plots.
    for y=0,210,17 do
        local x=180-y%32
        local a=rgb(empty,x,y);local c=rgb(empty,x+16,y)
        assert(a~=c,'Missing broad hatch')
    end
    print(string.format('PASS exact palette; split glyph %d black/%d white pixels; continuous broad hatch',black,white))
    art.clear()
end,debug.traceback)
_G.mp=real
if not ok then real.msg.error(err) end
real.add_timeout(.5,function() real.commandv('quit',ok and 0 or 1) end)
