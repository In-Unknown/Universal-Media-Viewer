-- Rolling +/-15 second view. Decode small reusable tiles asynchronously;
-- scrolling crops cached pictures, never spawns a decoder on the render loop.
local utils=require 'mp.utils'
local M={path=nil,duration=0,rate=48000,tiles={},jobs={},running=0,generation=0,revision=0,errors=0,position=0}
local tile_seconds,pixels_per_second=15,32
local prefix=utils.join_path(os.getenv('TEMP'),'mpv-spectrum-'..mp.get_property_number('pid')..'-')
local files,serial={},0
local function cancel()
    M.generation=M.generation+1
    for id in pairs(M.jobs) do mp.abort_async_command(id) end
    M.jobs={};M.running=0
end
function M.set(item,release)
    if M.path==item.path then M.duration=item.duration or M.duration;return end
    cancel()
    for _,t in pairs(M.tiles) do if release then release(t.path) end;os.remove(t.path) end
    M.path=item.path;M.duration=item.duration or 0;M.tiles={};M.rate=48000;M.errors=0
    local t=mp.get_property_native('current-tracks/audio') or {}
    M.rate=math.min(48000,tonumber(t['demux-samplerate']) or 48000)
end
function M.stop()
    cancel();for k,t in pairs(M.tiles) do if not t.ready then M.tiles[k]=nil end end
end
function M.clear() M.stop();M.path=nil;M.tiles={} end
local function request(index,changed)
    local start=index*tile_seconds;local length=math.min(tile_seconds,M.duration-start)
    if length<=0 then return end
    serial=serial+1;local path=prefix..serial..'.png';files[#files+1]=path
    local tile={index=index,start=start,duration=length,path=path,ready=false,used=mp.get_time()}
    M.tiles[index]=tile;M.running=M.running+1
    local width=math.max(2,math.floor(length*pixels_per_second+.5))
    local graph=string.format('[0:a:0]aresample=%d,showspectrumpic=s=%dx180:legend=disabled:scale=log:fscale=log:color=intensity:drange=90[out]',M.rate,width)
    local args={'ffmpeg','-v','error','-nostdin','-y','-threads','1','-ss',tostring(start),'-t',tostring(length),'-i',M.path,
        '-filter_complex_threads','1','-filter_complex',graph,'-map','[out]','-frames:v','1','-threads','1',path}
    local epoch=M.generation;local id
    id=mp.command_native_async({name='subprocess',args=args,playback_only=false,capture_stdout=true,capture_stderr=true},function(ok,r)
        if epoch~=M.generation then return end
        M.jobs[id]=nil;M.running=math.max(0,M.running-1)
        tile.ready=ok and r and r.status==0;tile.failed=not tile.ready
        if tile.failed then M.errors=M.errors+1;mp.msg.warn('Spectrum tile: '..tostring(r and r.stderr or 'decode failed')) end
        M.revision=M.revision+1;if changed then changed() end
    end)
    M.jobs[id]=true
end
function M.ensure(position,changed,release)
    if not M.path or M.duration<=0 then return end
    M.position=position
    local current=math.max(0,math.floor(position/tile_seconds))
    for _,i in ipairs({current,current+1,current-1,current+2,current-2}) do
        if i>=0 and i*tile_seconds<M.duration then
            local tile=M.tiles[i]
            if tile then tile.used=mp.get_time()
            elseif M.running<2 then request(i,changed) end
        end
    end
    -- At most the local neighborhood remains decoded. Revisiting a distant
    -- position regenerates bounded tiles rather than retaining a whole album.
    for index,t in pairs(M.tiles) do
        if math.abs(index-current)>3 and (t.ready or t.failed) then
            if release then release(t.path) end;os.remove(t.path);M.tiles[index]=nil
        end
    end
end
function M.visible(position)
    local out={}
    for _,tile in pairs(M.tiles) do
        if tile.ready and tile.start<position+15 and tile.start+tile.duration>position-15 then out[#out+1]=tile end
    end
    table.sort(out,function(a,b) return a.start<b.start end)
    return out
end
function M.status(position)
    local count=0;for _ in pairs(M.tiles) do count=count+1 end
    return {position=position,start=position-15,finish=position+15,duration=30,frequency_max=M.rate/2,
        tiles=count,ready=#M.visible(position),running=M.running,revision=M.revision,errors=M.errors}
end
mp.register_event('shutdown',function() cancel();for _,path in ipairs(files) do os.remove(path) end end)
return M
