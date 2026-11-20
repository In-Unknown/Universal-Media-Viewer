local utils=require 'mp.utils'
local native=assert(loadfile(mp.find_config_file('script-modules/viewer-native.lua')))()
local clipboard=assert(loadfile(mp.find_config_file('script-modules/viewer-clipboard-native.lua')))()
local capture=assert(loadfile(mp.find_config_file('script-modules/viewer-image-capture.lua')))()
local busy=false
local function toast(text) mp.commandv('script-message-to','viewer_feedback','toast',text) end
local function path()
    local p=mp.get_property('path','')
    if p:match('^%a[%w+.-]*://') then return nil end
    if not p:match('^%a:[/\\]') and not p:match('^[/\\]') then p=utils.join_path(mp.get_property('working-directory',''),p) end
    return utils.file_info(p) and p:gsub('/','\\') or nil
end
local function copy_file()
    local p=path();if not p then toast('当前没有可复制的本地文件');return end
    local ok,err=clipboard.file(native.handle(),p)
    toast(ok and '已复制文件' or err)
    mp.set_property_native('user-data/viewer/clipboard-result',{ok=ok,kind='file'})
end
local function copy_image()
    if busy then return end;busy=true
    local p=path()
    local viewport=mp.get_property_native('user-data/viewer/image-stream',{}).active
    capture(function(ok,frame)
        busy=false
        if not ok or type(frame)~='table' then toast('复制图片失败');return end
        local png
        -- Also offer original PNG bytes so consumers supporting PNG preserve alpha.
        if p then local f=io.open(p,'rb');if f then
            local head=f:read(8)
            if head=='\137PNG\13\10\26\10' then png=head..f:read('*a') end
            f:close()
        end end
        local success,err=clipboard.image(native.handle(),frame,png)
        toast(success and (viewport and '已复制当前可见区域；完整原图请复制图片文件' or '已复制图片') or err)
        mp.set_property_native('user-data/viewer/clipboard-result',{ok=success,kind='image',w=frame.w,h=frame.h})
    end)
end
local function copy()
    if mp.get_property_native('user-data/viewer/is-image',false) then copy_image() else copy_file() end
end
mp.register_script_message('copy',copy)
mp.register_script_message('copy-file',copy_file)
mp.register_script_message('copy-image',copy_image)
mp.add_key_binding('Ctrl+c','copy-media',copy)
