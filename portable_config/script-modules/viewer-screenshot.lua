local utils=require 'mp.utils'
local paths=assert(loadfile(mp.find_config_file('script-modules/viewer-paths.lua')))()
return function(show_toast)
    local pending
    local function cleanup(job)
        os.remove(job.temp);os.remove(job.writing);os.remove(job.temp..'.error');os.remove(job.temp..'.result')
    end
    mp.register_script_message('screenshot',function()
        if mp.get_property_native('user-data/viewer/mode')=='audio' then show_toast('音频没有可截图的视频画面');return end
        if pending then return end
        local pid=mp.get_property_number('pid')
        local job={temp=paths.file(string.format('mpv-capture-%d-%d.png',pid,mp.get_time()*1000000))}
        job.writing=job.temp..'.writing.png';pending=job
        local name=mp.get_property('filename/no-ext','截图'):gsub('[<>:"/\\|?*%c]','_')
        -- Truncate at UTF-8 boundaries, preserving non-Latin file names.
        local chars={};for c in name:gmatch('[%z\1-\127\194-\244][\128-\191]*') do if #chars<80 then chars[#chars+1]=c end end
        local pos=math.floor(mp.get_property_number('time-pos',0))
        name=string.format('%s_%02d-%02d-%02d.png',table.concat(chars),math.floor(pos/3600),math.floor(pos/60)%60,pos%60)
        mp.set_property_native('user-data/viewer/screenshot-state','dialog')
        mp.set_property_native('user-data/viewer/native-dialog-open',true)
        -- Both commands are asynchronous. Launch the dialog immediately while
        -- the clicked frame is encoded, instead of serializing startup + PNG.
        mp.command_native_async({name='subprocess',playback_only=false,capture_stdout=true,capture_stderr=true,
            args={mp.find_config_file('script-modules/viewer-dialog.exe'),'save',tostring(pid),job.temp,name,job.temp..'.result'}},
            function(ok,result,err)
                job.closed=true
                mp.set_property_native('user-data/viewer/native-dialog-open',false)
                local f=io.open(job.temp..'.result','rb');local raw=f and f:read('*a');if f then f:close() end
                local data=raw and utils.parse_json(raw)
                mp.set_property_native('user-data/viewer/screenshot-state',data and data.status or 'error')
                if data and data.status=='saved' then
                    mp.set_property_native('user-data/viewer/last-screenshot',data.path);show_toast('截图已保存')
                elseif not data or data.status~='cancelled' then
                    show_toast('截图保存失败');mp.msg.warn(data and data.message or (result and result.stderr) or err)
                end
                if job.encoded then cleanup(job);pending=nil end
            end)
        local mode=mp.get_property_native('user-data/viewer/image-stream',{}).active and 'window' or 'video'
        mp.command_native_async({'no-osd','screenshot-to-file',job.writing,mode},function(ok,_,err)
            job.encoded=true
            if job.closed then cleanup(job);pending=nil;return end
            if ok then ok,err=os.rename(job.writing,job.temp) end
            if not ok then
                local f=io.open(job.temp..'.error','w');if f then f:close() end
                mp.msg.warn(err or 'Screenshot encoding failed')
            end
        end)
    end)
    mp.register_event('shutdown',function() if pending then cleanup(pending) end end)
end
