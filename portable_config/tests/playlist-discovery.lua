-- Deterministic async failure/cancellation contract for the real playlist script.
local real_mp,real_require,real_loadfile=mp,require,loadfile
local directory=debug.getinfo(1,'S').source:sub(2):match('^(.*[/\\])') or './'
local json=real_require('mp.utils')
local function setup()
    local s={p={path='C:/one/1.png',['options/autocreate-playlist']='same',
        playlist={{filename='C:/one/1.png',current=true}}},jobs={},events={},messages={},continued=0,deferred=0,commands=0}
    local utils={parse_json=json.parse_json,
        split_path=function(p)return p:match('^(.*[/\\])'),p:match('([^/\\]+)$')end,
        join_path=function(a,b)return a..(a:match('[/\\]$') and '' or '/')..b end,
        file_info=function()return {is_file=true}end,
        readdir=function()return {'1.png','2.png'}end}
    local source={path=function(p)return p end,kind=function()return 'image'end}
    _G.require=function(name)if name=='mp.utils' then return utils end;return real_require(name)end
    _G.loadfile=function(path)
        if path=='test-source' then return function()return source end end
        return real_loadfile(path)
    end
    _G.mp={
        log=real_mp.log,
        find_config_file=function(path)
            if path=='script-modules/viewer-media-source.lua' then return 'test-source' end
            return directory..'../'..path
        end,
        get_property=function(k,default)return s.p[k] or default end,
        get_property_native=function(k,default)return s.p[k] or default end,
        get_time=function()return 0 end,
        set_property=function(k,v)s.p[k]=v end,
        set_property_native=function(k,v)s.p[k]=v end,
        set_property_number=function(k,v)s.p[k]=v end,
        observe_property=function()end,
        register_script_message=function(name,fn)s.messages[name]=fn end,
        register_event=function(name,fn)s.events[name]=fn end,
        add_hook=function(_,_,fn)s.hook=fn end,
        add_timeout=function(seconds,fn)
            assert(seconds<=120)
            local timer={fn=fn};function timer:kill()self.killed=true end
            s.timer=timer;return timer
        end,
        command_native_async=function(_,fn)
            local job={fn=fn};s.jobs[#s.jobs+1]=job;return #s.jobs
        end,
        abort_async_command=function(id)s.jobs[id].aborted=true end,
        commandv=function(name,a,b)
            s.commands=s.commands+1
            if name=='loadfile' then table.insert(s.p.playlist,{filename=a})
            elseif name=='playlist-clear' then
                for _,entry in ipairs(s.p.playlist) do if entry.current then s.p.playlist={entry};break end end
            elseif name=='playlist-unshuffle' or name=='script-message-to' then
            elseif name=='playlist-move' then
                local item=table.remove(s.p.playlist,a+1)
                table.insert(s.p.playlist,b>a and b or b+1,item)
            else error('Unexpected command '..name) end
        end,
    }
    assert(loadfile(directory..'../scripts/viewer-playlist.lua'))()
    function s.open()s.hook({defer=function()s.deferred=s.deferred+1 end,cont=function()s.continued=s.continued+1 end})end
    function s.reply(id,folder)
        s.jobs[id].fn(true,{status=0,stdout=json.format_json({source='explorer',explorer_views=1,files={folder..'/2.png',folder..'/1.png'}})})
    end
    return s
end
local ok,err=xpcall(function()
    local s=setup();s.open()
    assert(s.deferred==0 and s.continued==0 and #s.p.playlist==1)
    assert(s.p['file-local-options/autocreate-playlist']=='no' and s.p['user-data/viewer/playlist-discovery-pending'])
    s.reply(1,'C:/one')
    assert(not s.p['user-data/viewer/playlist-discovery-pending'])
    assert(s.continued==0 and s.p.playlist[1].filename=='C:/one/2.png')
    assert(s.p['user-data/viewer/source-playlist'].order=='explorer')
    local count=s.commands;s.timer.fn();assert(s.commands==count and s.continued==0)
    print('PASS Explorer completion wins once')

    s=setup();s.open();s.timer.fn()
    assert(s.jobs[1].aborted and s.continued==0)
    assert(s.p['user-data/viewer/source-playlist'].order=='natural-name')
    count=s.commands;s.reply(1,'C:/one');assert(s.commands==count and s.continued==0)
    print('PASS timeout falls back and late result cannot reorder')

    s=setup();s.open();s.p.path='C:/two/1.png';s.p.playlist={{filename=s.p.path,current=true}};s.open()
    assert(s.jobs[1].aborted and s.commands==0 and s.continued==0)
    local before=s.commands
    s.reply(1,'C:/one');assert(s.commands==before)
    s.reply(2,'C:/two');assert(s.continued==0 and #s.p.playlist==2)
    assert(s.p.playlist[1].filename=='C:/two/2.png')
    print('PASS superseded source never changes the new playlist')

    s=setup();s.open();s.events.shutdown();s.reply(1,'C:/one')
    assert(s.jobs[1].aborted and s.commands==0 and s.continued==0)
    for _,mode in ipairs({'disabled','explicit','multiple'}) do
        s=setup()
        if mode=='disabled' then s.p['options/autocreate-playlist']='no'
        elseif mode=='explicit' then s.p.playlist[1]['playlist-path']='list.m3u'
        else table.insert(s.p.playlist,{filename='C:/one/2.png'}) end
        s.open();assert(#s.jobs==0 and s.commands==0)
    end
    print('PASS shutdown, explicit lists and disabled discovery')

    s=setup();s.messages['toggle-flatten']();s.messages['toggle-flatten']()
    assert(s.jobs[1].aborted)
    local before=s.commands
    s.reply(1,'C:/one');assert(s.commands==before)
    s.reply(2,'C:/one')
    assert(not s.p['user-data/viewer/flatten-folders'] and s.p['user-data/viewer/playlist-generation']==1)
    assert(s.p.playlist[2].current and #s.p.playlist==2)
    print('PASS rapid toggle discards superseded recursive scan')

    s=setup();s.messages['toggle-flatten']();s.jobs[1].fn(false,{status=4})
    assert(not s.p['user-data/viewer/flatten-folders'] and #s.p.playlist==1)
    s.messages['toggle-flatten']();s.reply(2,'C:/missing')
    assert(not s.p['user-data/viewer/flatten-folders'] and #s.p.playlist==1)
    print('PASS scan failure or missing current file preserves previous list')

    s=setup();s.messages['toggle-flatten']();s.p.path='C:/two/1.png';s.p.playlist={{filename=s.p.path,current=true}};s.open()
    assert(s.jobs[1].aborted)
    local before=s.commands
    s.reply(1,'C:/one');assert(s.commands==before)
    s.reply(2,'C:/two');assert(#s.p.playlist==2 and not s.p['user-data/viewer/flatten-folders'])
    print('PASS file change cancels recursive scan before stale completion')
end,debug.traceback)
_G.mp,_G.require,_G.loadfile=real_mp,real_require,real_loadfile
if not ok then require('mp.msg').error(err) end
real_mp.add_timeout(.1,function() real_mp.commandv('quit',ok and '0' or '1') end)
