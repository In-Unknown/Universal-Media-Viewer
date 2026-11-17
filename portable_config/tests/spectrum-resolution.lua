-- Real PCM validation: refinement must discover new samples, not interpolate
-- the previous coarse RMS values. Run after spectrum-resolution.py creates WAV.
local base=mp.get_property('working-directory')..'/portable_config/'
local spectrum=assert(loadfile(base..'script-modules/viewer-audio-spectrum.lua'))()
local phase=0
local file=assert(io.open(base..'cache/spectrum-resolution/detail.wav','rb'))
local pcm=file:read('*a');file:close()
assert(pcm:sub(37,40)=='data','Expected generated PCM WAV')
local function expected(first,count)
    local sum=0
    for i=first,first+count-1 do
        local lo,hi=pcm:byte(45+i*2,46+i*2)
        local v=lo+hi*256;if v>=32768 then v=v-65536 end
        sum=sum+(v/32768)^2
    end
    return 10*math.log(sum/count)/math.log(10)
end
mp.register_event('file-loaded',function()
    spectrum.set({path=mp.get_property('path'),duration=mp.get_property_number('duration')})
    mp.add_periodic_timer(.05,function()
        local ok,err=xpcall(function()
            spectrum.ensure(4,nil,nil,phase==2 and {w=1664,h=500} or phase>0 and {w=832,h=316} or nil)
            if spectrum.refining(4) then return end
            if phase==0 then
                assert(spectrum.visible(4)[1].level_step>.03)
                spectrum.zoom(-14)
                spectrum.ensure(4,nil,nil,{w=832,h=316})
                assert(spectrum.refining(4),'Expected async refinement')
                assert(#spectrum.visible(4)>0,'Coarse fallback disappeared')
                phase=1
            elseif phase==1 then
                local tiles=spectrum.visible(4);local worst=0;local min_db,max_db=0,-100
                for x=0,831 do
                    local time=3+(x+.5)*2/832;local best
                    for _,t in ipairs(tiles) do if time>=t.start and time<t.finish then best=t end end
                    assert(best and best.level_step<=2/832,'A pixel still uses coarse data')
                    local n=math.floor((time-best.start)/best.level_step)
                    local count=math.floor(best.level_step*48000+.5)
                    local first=math.floor(best.start*48000+.5)+n*count
                    local db=best.levels[n+1]
                    worst=math.max(worst,math.abs(db-expected(first,count)))
                    min_db=math.min(min_db,db);max_db=math.max(max_db,db)
                end
                assert(worst<.02,'RMS/sample grid drift: '..worst)
                assert(max_db-min_db>18,'4 ms amplitude detail was averaged away')
                print(string.format('PASS 832 pixel columns; PCM RMS max error %.6f dB; recovered range %.3f dB; coarse fallback retained',worst,max_db-min_db))
                spectrum.ensure(4,nil,nil,{w=1664,h=500})
                assert(#spectrum.visible(4)>0,'Resize discarded fallback')
                phase=2
            elseif phase==2 then
                local status=spectrum.status(4)
                assert(status.target_step<=2/1664 and status.target_height==277)
                assert(status.tiles<=26 and status.running<=2)
                print('PASS doubled pixel width and increased height trigger new analysis; bounded cache/jobs')
                phase=3;mp.commandv('quit',0)
            end
        end,debug.traceback)
        if not ok then mp.msg.error(err);mp.commandv('quit',1) end
    end)
end)
mp.add_timeout(20,function() mp.msg.error('Refinement timeout');mp.commandv('quit',1) end)
