-- Low-rate asynchronous video sampling; eased shadows never trigger decoding.
local M={until_time=0}
local samples,dim,job,clock=nil,nil,nil,0
local epoch,paused_key=0,nil
local weights={}
local function linear(v) v=v/255;return v<=.04045 and v/12.92 or ((v+.055)/1.055)^2.4 end
local function luminance(b,g,r) return .2126*linear(r)+.7152*linear(g)+.0722*linear(b) end
mp.observe_property('osd-dimensions','native',function(_,d) dim=d end)
local function accept(grid,changed)
    local different=not samples
    if samples then for i=0,191 do if math.abs((grid[i] or 0)-(samples[i] or 0))>.005 then different=true;break end end end
    if not different then return end
    samples=grid;M.until_time=mp.get_time()+.35
    for _,weight in pairs(weights) do weight.time=mp.get_time() end
    if changed then changed() end
end
local static_source
function M.sample(enabled,changed,source_grid)
    if not enabled then return end
    if source_grid then
        -- Audio already owns its static background pixels. Never ask the VO
        -- for a synchronous GPU readback to rediscover the same luminance.
        if source_grid~=static_source then
            static_source=source_grid
            if job then epoch=epoch+1;mp.abort_async_command(job);job=nil end
            accept(source_grid,changed)
        end
        return
    end
    if job or mp.get_time()-clock<.6 then return end
    if mp.get_property_native('window-minimized',false) then return end
    local key=mp.get_property_native('pause',false) and tostring(mp.get_property_number('time-pos',0)) or nil
    if key and key==paused_key and samples then return end
    local token=epoch
    clock=mp.get_time()
    job=mp.command_native_async({'screenshot-raw','video'},function(ok,f)
        if token~=epoch then return end
        job=nil
        if not ok or type(f)~='table' or f.format~='bgr0' or not f.data then return end
        local grid={}
        for y=0,11 do for x=0,15 do
            local at=math.min(f.h-1,math.floor((y+.5)*f.h/12))*f.stride+math.min(f.w-1,math.floor((x+.5)*f.w/16))*4+1
            local b,g,r=f.data:byte(at,at+2)
            if r then grid[y*16+x]=luminance(b,g,r) end
        end end
        paused_key=key
        accept(grid,changed)
    end)
end
function M.moving() return mp.get_time()<M.until_time end
function M.tags(x,y,size,color,backdrop_alpha)
    if not samples or not dim then return '' end
    local d=dim;local vw=d.w-(d.ml or 0)-(d.mr or 0);local vh=d.h-(d.mt or 0)-(d.mb or 0)
    if vw<=0 or vh<=0 then return '' end
    local gx=math.max(0,math.min(15,math.floor((x-(d.ml or 0))/vw*16)))
    local gy=math.max(0,math.min(11,math.floor((y-(d.mt or 0))/vh*12)))
    local background=0
    for yy=math.max(0,gy-1),math.min(11,gy+1) do for xx=math.max(0,gx-1),math.min(15,gx+3) do background=math.max(background,samples[yy*16+xx] or 0) end end
    background=background*(1-(backdrop_alpha or 0))^2.2
    local b,g,r=color:match('(%x%x)(%x%x)(%x%x)');if not r then return '' end
    local foreground=luminance(tonumber(b,16),tonumber(g,16),tonumber(r,16))
    if foreground<.3 then return '' end -- dark text belongs to opaque light panels
    local limit=math.max(0,(foreground+.05)/4.5-.05)
    -- ASS composites encoded RGB, not linear luminance. Solve for opacity
    -- after compositing; treating linear luminance as RGB made shadows too dark.
    local target=background>limit and math.min(.64,1-(limit/math.max(.001,background))^(1/2.2)) or 0
    local id=gx..':'..gy..':'..color;local now=mp.get_time();local old=weights[id] or {value=0,time=now-.016}
    old.value=old.value+(target-old.value)*(1-math.exp(-12*math.max(0,now-old.time)));old.time=now;weights[id]=old
    if old.value<.005 then return '' end
    return string.format('{\\bord%g\\blur%g\\3c&H000000&\\3a&H%02X&}',size*.12,size*.42,math.floor(255*(1-old.value)))
end
mp.register_event('start-file',function()
    epoch=epoch+1;samples=nil;static_source=nil;weights={};paused_key=nil;M.until_time=0
    if job then mp.abort_async_command(job);job=nil end
end)
return M
