-- Multi-resolution sample-aligned tiles. A new viewport refines asynchronously
-- while the renderer keeps the best already decoded data at every position.
local utils=require 'mp.utils'
local tools=assert(loadfile(mp.find_config_file('script-modules/viewer-tools.lua')))()
local source=assert(loadfile(mp.find_config_file('script-modules/viewer-media-source.lua')))()
local M={path=nil,duration=0,rate=48000,tiles={},jobs={},running=0,generation=0,revision=0,errors=0,position=0,span=15}
local viewport,grid_key
local paths=assert(loadfile(mp.find_config_file('script-modules/viewer-paths.lua')))()
local prefix=paths.file('mpv-spectrum-'..mp.get_property_number('pid')..'-')
local files,serial={},0
local function cancel()
    M.generation=M.generation+1
    for id in pairs(M.jobs) do mp.abort_async_command(id) end
    M.jobs={};M.running=0
end
local function prepare_input(item)
    if M.input or M.input_generation==M.generation then return end
    local token=M.generation;M.input_generation=token
    source.prepare(item.path,function(input)
        if token==M.generation then M.input=input;if not input then M.errors=M.errors+1 end end
    end)
end
function M.set(item,release)
    local t=mp.get_property_native('current-tracks/audio') or {}
    local rate=mp.get_property_number('viewer-audio-source-rate') or tonumber(t['demux-samplerate']) or 48000
    if rate<=0 then rate=48000 end
    if M.path==item.path and M.audio_id==t.id and M.rate==rate then M.duration=item.duration or M.duration;prepare_input(item);return end
    cancel()
    for _,t in pairs(M.tiles) do if release then release(t.path) end;os.remove(t.path) end
    M.path=item.path;M.duration=item.duration or 0;M.tiles={};M.rate=48000;M.errors=0;M.span=15;grid_key=nil;viewport=nil
    M.input=item.input or source.byte_input(item.path);prepare_input(item)
    M.target_step=nil;M.target_height=nil
    M.audio_id=t.id;M.has_audio=t.id~=nil;M.audio_index=tonumber(t['ff-index'])
    M.rate=rate
end
function M.stop()
    cancel();for k,t in pairs(M.tiles) do if not t.ready then M.tiles[k]=nil end end
end
function M.clear() M.stop();M.path=nil;M.tiles={} end
function M.zoom(delta)
    local span=M.span
    local direction=delta<0 and -1 or 1
    -- At maximum zoom the full window (twice span) covers one source sample.
    local minimum=.5/M.rate
    for _=1,math.abs(delta) do
        -- Use integer marks within each decimal decade. At a nondecimal
        -- sample-period endpoint, zooming out selects the next full mark.
        local decade=10^math.floor(math.log10(span)+(direction<0 and -1e-10 or 1e-10))
        local step=math.min(1,decade)
        local mark=direction<0 and math.ceil(span/step-1e-9)-1 or math.floor(span/step+1e-9)+1
        span=math.max(minimum,math.min(math.max(15,M.duration/2),mark*step))
    end
    if span==M.span then return end
    M.span=span;M.revision=M.revision+1
end
local function request(index,spec,changed)
    local start_sample=index*spec.columns*spec.samples
    local start=start_sample/M.rate;local length=math.min(spec.columns*spec.samples/M.rate,M.duration-start)
    if length<=0 then return end
    serial=serial+1;local path=prefix..serial..'.png';files[#files+1]=path
    local width=math.max(2,math.ceil(length*M.rate/spec.samples-1e-7))
    local tile={index=index,start=start,duration=width*spec.samples/M.rate,finish=start+length,path=path,ready=false,used=mp.get_time(),height=spec.height,grid=spec.key}
    M.tiles[spec.key..':'..index]=tile;M.running=M.running+1
    -- One decode supplies both frequency energy and real per-column RMS dBFS.
    local samples=spec.samples
    tile.level_step=samples/M.rate
    local stream=M.audio_index and ('0:'..M.audio_index) or '0:a:0'
    -- Warm the codec before analysis, and the FFT on both sides of each tile.
    -- All offsets stay on the sample/column grid so cropping preserves identity.
    local guard=math.ceil(math.max(8192,M.rate*.15)/samples)
    local before=math.min(guard,math.floor(start_sample/samples))
    local analysis_sample=start_sample-before*samples
    local decode_sample=math.max(0,analysis_sample-M.rate)
    local trim=analysis_sample-decode_sample
    local columns=width+before+guard
    local total=columns*samples
    local graph=string.format('[%s]aresample=%d,atrim=start_sample=%d,asetpts=PTS-STARTPTS,apad=whole_len=%d,atrim=end_sample=%d,asplit[spec][level];[spec]showspectrumpic=s=%dx%d:legend=disabled:scale=log:fscale=log:color=intensity:drange=90,crop=%d:%d:%d:0[out];[level]atrim=start_sample=%d:end_sample=%d,asetpts=PTS-STARTPTS,asetnsamples=n=%d:p=0,astats=metadata=1:reset=1:measure_perchannel=none:measure_overall=RMS_level,ametadata=mode=print:key=lavfi.astats.Overall.RMS_level:file=-[stats]',stream,M.rate,trim,total,total,columns,spec.height,width,spec.height,before,before*samples,(before+width)*samples,samples)
    local args={tools.ffmpeg,'-v','error','-nostdin','-y','-threads','1','-ss',string.format('%.12f',decode_sample/M.rate),'-t',string.format('%.12f',(trim+total)/M.rate),'-i',M.input,
        '-filter_complex_threads','1','-filter_complex',graph,'-map','[out]','-frames:v','1','-threads','1',path,'-map','[stats]','-f','null','NUL'}
    local epoch=M.generation;local id
    id=mp.command_native_async({name='subprocess',args=args,playback_only=false,capture_stdout=true,capture_stderr=true},function(ok,r)
        if epoch~=M.generation then os.remove(path);return end
        M.jobs[id]=nil;M.running=math.max(0,M.running-1)
        tile.ready=ok and r and r.status==0;tile.failed=not tile.ready
        tile.levels={}
        if tile.ready then
            for value in (r.stdout or ''):gmatch('lavfi%.astats%.Overall%.RMS_level=([^\r\n]+)') do
                tile.levels[#tile.levels+1]=tonumber(value) or -math.huge
            end
        end
        if tile.failed then M.errors=M.errors+1;mp.msg.warn('Spectrum tile: '..tostring(r and r.stderr or 'decode failed')) end
        M.revision=M.revision+1;if changed then changed() end
    end)
    M.jobs[id]=true
end
function M.ensure(position,changed,release,bounds)
    if not M.path or not M.input or M.duration<=0 or not M.has_audio or not tools.available() then return end
    M.position=position
    if bounds and bounds.w and bounds.w>0 then viewport=bounds end
    local spec={samples=math.max(1,math.floor(viewport and M.rate*2*M.span/math.floor(viewport.w) or M.rate/32)),
        columns=viewport and math.max(512,math.ceil(viewport.w/4)) or 480,
        height=viewport and math.max(32,math.floor((viewport.h-4)*.56)) or 180}
    spec.key=spec.samples..':'..spec.columns..':'..spec.height
    if grid_key~=spec.key then
        M.stop();grid_key=spec.key;M.revision=M.revision+1
    end
    M.target_step=spec.samples/M.rate;M.target_height=spec.height
    local tile_seconds=spec.samples*spec.columns/M.rate
    local current=math.max(0,math.floor(position/tile_seconds))
    local radius=math.ceil(M.span/tile_seconds)+1
    local indices={current}
    for n=1,radius do indices[#indices+1]=current+n;indices[#indices+1]=current-n end
    for _,i in ipairs(indices) do
        if i>=0 and i*tile_seconds<M.duration then
            local tile=M.tiles[spec.key..':'..i]
            if tile then tile.used=mp.get_time()
            elseif M.running<2 then request(i,spec,changed) end
        end
    end
    -- At most the local neighborhood remains decoded. Revisiting a distant
    -- position regenerates bounded tiles rather than retaining a whole album.
    local retained={}
    local keep=math.max(3*M.span,(radius+1)*tile_seconds)
    for index,t in pairs(M.tiles) do
        if (t.finish<position-keep or t.start>position+keep) and (t.ready or t.failed) then
            if release then release(t.path) end;os.remove(t.path);M.tiles[index]=nil
        elseif t.ready or t.failed then retained[#retained+1]={key=index,tile=t} end
    end
    table.sort(retained,function(a,b) return a.tile.used>b.tile.used end)
    for i=25,#retained do
        local entry=retained[i]
        if release then release(entry.tile.path) end;os.remove(entry.tile.path);M.tiles[entry.key]=nil
    end
end
function M.refining(position)
    if not M.has_audio or not M.target_step then return false end
    local cursor=math.max(0,position-M.span);local last=math.min(M.duration,position+M.span)
    local fine={}
    for _,tile in pairs(M.tiles) do
        if tile.ready and tile.grid==grid_key then fine[#fine+1]=tile end
    end
    table.sort(fine,function(a,b) return a.start<b.start end)
    for _,tile in ipairs(fine) do
        if tile.start<=cursor+1e-6 and tile.finish>cursor then cursor=tile.finish end
        if cursor>=last-1e-6 then return false end
    end
    return cursor<last-1e-6
end
function M.visible(position)
    local out={}
    for _,tile in pairs(M.tiles) do
        if tile.ready and tile.start<position+M.span and tile.finish>position-M.span then out[#out+1]=tile end
    end
    table.sort(out,function(a,b)
        -- A completed current-view tile supersedes every fallback, including
        -- a finer cached tile that is now too dense for this zoom level.
        if (a.grid==grid_key)~=(b.grid==grid_key) then return b.grid==grid_key end
        if a.level_step~=b.level_step then return a.level_step>b.level_step end
        if a.height~=b.height then return a.height<b.height end
        return a.start<b.start
    end)
    return out
end
function M.status(position)
    local count=0;for _ in pairs(M.tiles) do count=count+1 end
    return {position=position,start=position-M.span,finish=position+M.span,duration=M.span*2,frequency_max=M.rate/2,
        tiles=count,ready=#M.visible(position),running=M.running,revision=M.revision,errors=M.errors,
        has_audio=M.has_audio,level_unit='dBFS',level_measure='RMS',level_columns=(M.visible(position)[1] and #(M.visible(position)[1].levels or {})) or 0,
        target_step=M.target_step,target_height=M.target_height,refining=M.refining(position),pixel_width=viewport and math.floor(viewport.w) or 0}
end
mp.register_event('shutdown',function() cancel();for _,path in ipairs(files) do os.remove(path) end end)
return M
