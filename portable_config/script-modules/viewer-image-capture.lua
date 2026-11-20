-- A streamed image's decoder frame is an internal atlas. Capture the rendered
-- canvas, never publish atlas/header pixels to the clipboard or Windows Shell.
return function(callback)
    local stream=mp.get_property_native('user-data/viewer/image-stream',{})
    local viewport=stream.active
    local margins={}
    for _,side in ipairs({'left','right','top','bottom'}) do
        margins[side]=mp.get_property_number('video-margin-ratio-'..side,0)
    end
    return mp.command_native_async({'screenshot-raw',viewport and 'window' or 'video'},function(ok,f)
        if viewport and ok and type(f)=='table' and f.format=='bgr0' and f.data then
            local x,y=math.floor(f.w*margins.left+.5),math.floor(f.h*margins.top+.5)
            local w=f.w-x-math.floor(f.w*margins.right+.5)
            local h=f.h-y-math.floor(f.h*margins.bottom+.5)
            if w<1 or h<1 then callback(false);return end
            local rows={}
            for row=y,y+h-1 do
                local start=row*f.stride+x*4+1
                rows[#rows+1]=f.data:sub(start,start+w*4-1)
            end
            f={w=w,h=h,stride=w*4,format=f.format,data=table.concat(rows)}
        end
        callback(ok,f)
    end)
end
