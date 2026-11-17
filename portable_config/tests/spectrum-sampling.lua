local base=mp.get_property('working-directory')..'/portable_config/'
local sampling=assert(loadfile(base..'script-modules/viewer-spectrum-sampling.lua'))()
local ok,err=xpcall(function()
    local values={};for i=1,512 do values[i]=i%2==0 and 0 or -math.huge end
    local fine={start=0,duration=8,level_step=1/64,levels=values}
    for phase=0,63 do
        local left=2+phase/6400
        local levels=sampling.levels(sampling.segments({fine},left,left+2),left,.25,8)
        for x=0,7 do
            assert(math.abs(levels[x]+3.01029995664)<1e-6,'Fine fallback aliases while scrolling')
        end
    end
    local coarse={start=0,duration=8,level_step=1,levels={-12,-12,-12,-12,-12,-12,-12,-12}}
    local partial={start=2,duration=4,level_step=1,levels={-math.huge,-math.huge,-math.huge,-math.huge}}
    local parts=sampling.segments({coarse,partial},0,8)
    assert(#parts==3 and parts[1].finish==2 and parts[2].start==2 and parts[2].finish==6 and parts[3].start==6)
    local levels=sampling.levels(parts,0,1,8)
    assert(math.abs(levels[0]+12)<1e-9 and levels[3]==-math.huge and math.abs(levels[7]+12)<1e-9,'Coverage overlaps or old data survives')
    parts=sampling.segments({fine,coarse},0,8)
    assert(#parts==1 and parts[1].tile==coarse,'Current-scale result must override fallback')
    print('PASS 64 subpixel phases: energy averaged, no alias; disjoint ownership; current-scale priority')
end,debug.traceback)
if not ok then mp.msg.error(err) end
mp.add_timeout(.1,function() mp.commandv('quit',ok and 0 or 1) end)
