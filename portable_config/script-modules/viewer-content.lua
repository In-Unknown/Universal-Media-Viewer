-- Bounded content hints, never filename-based decoder selection. Validation and
-- unknown/ambiguous formats belong to the actual media decoder.
if _G.__viewer_content then return _G.__viewer_content end
local M={};_G.__viewer_content=M
local camera_extensions={}
local camera_file=io.open(mp.find_config_file('windows/camera-raw-extensions.conf') or '', 'rb')
if camera_file then for line in camera_file:lines() do if line:match('^[%w]+$') then camera_extensions[line]=true end end;camera_file:close() end
local signatures={}
local path=mp.find_config_file('windows/media-signatures.conf')
local file=path and io.open(path,'rb')
if file then
    for line in file:lines() do
        if not line:match('^%s*#') and not line:match('^%s*$') then
            local format,kind,label,tests=line:match('^([%w]+)|(%a+)|([^|]+)|([^%s]+)%s*$')
            assert(format,'Invalid media signature')
            local entry={format=format,kind=kind,label=label,tests={}}
            for item in tests:gmatch('[^;]+') do
                local offset,hex=item:match('^(%d+):(%x+)$')
                assert(offset and #hex%2==0,'Invalid signature bytes')
                local bytes=hex:gsub('%x%x',function(b)return string.char(tonumber(b,16))end)
                offset=tonumber(offset);assert(offset+#bytes<=64,'Unbounded media signature')
                entry.tests[#entry.tests+1]={offset=offset,bytes=bytes}
            end
            signatures[#signatures+1]=entry
        end
    end
    file:close()
end
local function svg_root(head)
    head=head:gsub('^\239\187\191','')
    while true do
        head=head:gsub('^%s+','')
        local close
        if head:sub(1,2)=='<?' then close='?>'
        elseif head:sub(1,4)=='<!--' then close='-->'
        elseif head:sub(1,9)=='<!DOCTYPE' then close='>' end
        if not close then break end
        local last=head:find(close,1,true);if not last then return false end
        head=head:sub(last+#close)
    end
    return head:match('^<svg[%s/>]')~=nil
end
local function dng_header(head)
    local order=head:sub(1,2);if #head<8 or (order~='II' and order~='MM') then return false end
    local function number(pos,n)
        local value=0
        for i=0,n-1 do value=value+(head:byte(pos+i) or 0)*2^((order=='II' and i or n-1-i)*8) end
        return value
    end
    if number(3,2)~=42 then return false end
    local offset=number(5,4)+1;if offset>#head-1 then return false end
    for i=0,number(offset,2)-1 do
        local p=offset+2+12*i;if p+11>#head then break end
        if number(p,2)==50706 and number(p+2,2)==1 and number(p+4,4)==4 and head:byte(p+8)==1 then return true end
    end
    return false
end
function M.read(path)
    if not path or path:match('^%a[%w+.-]*://') then return nil end
    local input=io.open(path,'rb');if not input then return nil end
    local head=input:read(4096) or '';input:close()
    for _,entry in ipairs(signatures) do
        local matches=true
        for _,test in ipairs(entry.tests) do
            if head:sub(test.offset+1,test.offset+#test.bytes)~=test.bytes then matches=false;break end
        end
        if matches then
            -- TIFF is also a camera RAW container. Route ambiguous RAW-named
            -- TIFF to a validating decoder, never display its embedded preview.
            if entry.format=='tif' then
                if dng_header(head) then return {format='raw',kind='image',label='DNG camera RAW'} end
                local ext=(path:match('%.([^./\\]+)$') or ''):lower()
                if camera_extensions[ext] then
                    return {format='raw',kind='image',label='Camera RAW / TIFF'}
                end
            end
            return entry
        end
    end
    if svg_root(head) then return {format="svg",kind="image",label="SVG"} end
    if #head>=16 then
        local function be(p) return head:byte(p)*256+head:byte(p+1) end
        if be(1)>=1 and be(1)<=3 and be(3)>=8 and be(3)<=779 and be(5)>0 and be(5)<=32 and be(7)>0 and be(7)<=8 and be(9)>0 and be(11)>0 and be(13)>0 and be(15)>0 then
            return {format='gem',kind='image',label='GEM raster'}
        end
        if be(1)>0 and be(3)>0 and (be(9)==8 or be(9)==24) then return {format='pix',kind='image',label='Alias PIX'} end
        if #head>=18 then
            local kind,depth=head:byte(3),head:byte(17)
            if head:byte(2)==0 and be(4)==0 and be(6)==0 and head:byte(8)==0 and be(13)>0 and be(15)>0 and head:byte(18)<64 and
                (((kind==2 or kind==10) and (depth==24 or depth==32)) or ((kind==3 or kind==11) and depth==8)) then
                return {format='targa',kind='image',label='TGA'}
            end
        end
    end
    if path:lower():match("%.ai$") and head:sub(1,5)=="%PDF-" then return {format="ai",kind="image",label="Adobe Illustrator (PDF compatible)"} end
end
function M.label(path,format,codec)
    local detected=M.read(path);if detected then return detected.label end
    local names={png='PNG',mjpeg='JPEG',jpeg2000='JPEG 2000',tiff='TIFF',psd='PSD',
        exr='EXR',webp='WebP',gif='GIF',bmp='BMP',jpegxl='JPEG XL',av1='AV1',
        mp3='MP3',flac='FLAC',wav='WAVE',aac='AAC',mpegts='MPEG-TS',mpeg='MPEG-PS',
        ['mov,mp4,m4a,3gp,3g2,mj2']='MP4 / QuickTime', ['matroska,webm']='Matroska / WebM'}
    if format=='image2' or format=='image2pipe' then return names[codec] or (codec or ''):upper() end
    format=(format or ''):gsub('_pipe$','')
    return names[format] or (format~='' and format:upper() or '未知')
end
return M
