-- File facts only. No renderer, output device, cache or per-frame counters.
local utils=require 'mp.utils'
local source=assert(loadfile(mp.find_config_file('script-modules/viewer-media-source.lua')))()
local M={}
local function container(path,format)
    local ext=(path:gsub('%?.*$',''):match('%.([^./\\]+)$') or ''):lower()
    local names={mp4='MP4',m4v='MP4',m4a='M4A',mov='QuickTime',qt='QuickTime',
        mkv='Matroska',mka='Matroska',webm='WebM',avi='AVI',mpg='MPEG-PS',mpeg='MPEG-PS',
        ts='MPEG-TS',m2ts='MPEG-TS',mts='MPEG-TS',rm='RealMedia',rmvb='RealMedia',
        wmv='ASF / Windows Media',asf='ASF',flv='FLV',ogv='Ogg',ogg='Ogg',mp3='MP3',flac='FLAC',wav='WAVE'}
    local file=io.open(path,'rb')
    local head=file and file:read(64) or '';if file then file:close() end
    if head:sub(5,8)=='ftyp' then
        local brand=head:sub(9,12)
        if brand=='qt  ' then return 'QuickTime (.mov)' end
        if brand:match('^M4A') then return 'M4A' end
        if brand:match('^3g') then return '3GPP' end
        if brand=='avif' or brand=='avis' then return 'AVIF' end
        if brand:match('^hei') or brand=='mif1' then return 'HEIF' end
        return 'MP4'
    elseif head:sub(1,4)=='RIFF' then
        if head:sub(9,12)=='AVI ' then return 'AVI' elseif head:sub(9,12)=='WAVE' then return 'WAVE' end
    elseif head:sub(1,4)=='.RMF' then return 'RealMedia' end
    if head:sub(1,4)=='\026\069\223\163' then return head:find('webm',1,true) and 'WebM' or 'Matroska' end
    local detected={avi='AVI',mpeg='MPEG-PS',mpegts='MPEG-TS',asf='ASF / Windows Media',flv='FLV',ogg='Ogg',flac='FLAC',mp3='MP3',wav='WAVE',rm='RealMedia'}
    if detected[format] then return detected[format] end
    if names[ext] then return names[ext] end
    if format=='matroska,webm' then return 'Matroska' end
    if format=='mov,mp4,m4a,3gp,3g2,mj2' then return 'MP4 / QuickTime 容器' end
    return ext~='' and ext:upper() or format
end
local function bitrate(value)
    if not value or value<=0 then return nil end
    return value>=1000000 and string.format('%.2f Mbps',value/1000000) or string.format('%.0f kbps',value/1000)
end
function M.read()
    local sections,current={},nil
    local function section(title) current={title=title,rows={}};sections[#sections+1]=current end
    local function row(key,value)
        if value~=nil and value~='' then current.rows[#current.rows+1]={key=key,value=tostring(value)} end
    end
    local path=mp.get_property('path','')
    if not path:match('^%a[%w+.-]*://') and not path:match('^%a:[/\\]') and not path:match('^[/\\]') then
        path=utils.join_path(mp.get_property('working-directory',''),path)
    end
    local file=utils.file_info(path)
    local duration=mp.get_property_number('duration')
    local bytes=file and file.size or mp.get_property_number('file-size')
    section('文件')
    row('文件名',mp.get_property('filename'))
    local format=mp.get_property('file-format','')
    row('容器格式',source.container(path,format) or container(path,format))
    if bytes then row('文件大小',utils.format_bytes_humanized(bytes)) end
    if duration then row('时长',string.format('%02d:%02d:%06.3f',math.floor(duration/3600),math.floor(duration/60)%60,duration%60)) end
    local media_bytes=source.adapted(path) and mp.get_property_number('file-size') or bytes
    if media_bytes and duration and duration>0 then row('平均总码率',bitrate(media_bytes*8/duration)) end
    if file and file.mtime then row('修改时间',os.date('%Y-%m-%d %H:%M:%S',file.mtime)) end
    local metadata=mp.get_property_native('metadata') or {}
    local normalized={};for k,v in pairs(metadata) do normalized[k:lower()]=v end
    if normalized.title and normalized.title~=mp.get_property('filename/no-ext') then row('标题',normalized.title) end
    row('创建日期',normalized.creation_time or normalized.date)
    local tracks=mp.get_property_native('track-list') or {}
    local videos,audios,subs={},{},{}
    for _,t in ipairs(tracks) do
        local target=t.type=='video' and videos or t.type=='audio' and audios or t.type=='sub' and subs
        if target then target[#target+1]=t end
    end
    local function codec(t)
        row('编码',t['codec-desc'] or t.codec);row('规格',t['codec-profile'])
        if t.lang and t.lang~='und' then row('语言',t.lang) end
        row('轨道标题',t.title);row('码率',bitrate(t['demux-bitrate']))
    end
    for i,t in ipairs(videos) do
        section(#videos>1 and ('视频轨道 '..i) or '视频')
        codec(t)
        local p=t.selected and mp.get_property_native('video-params') or {}
        p=p or {}
        local w,h=t['demux-w'] or p.w,t['demux-h'] or p.h
        if w and h then row('分辨率',string.format('%d × %d',w,h));row('画面比例',string.format('%.2f:1',p.aspect or w/h)) end
        local fps=t['demux-fps'] or (t.selected and mp.get_property_number('container-fps'))
        if fps and fps>0 then row('帧率',string.format('%.3f fps',fps)) end
        row('像素格式',p['hw-pixelformat'] or p.pixelformat)
        row('色阶',p.colorlevels);row('色彩矩阵',p.colormatrix);row('原色',p.primaries);row('传递函数',p.gamma)
        if p['chroma-location']~='unknown' then row('色度位置',p['chroma-location']) end
        if p.rotate and p.rotate~=0 then row('旋转角度',p.rotate..'°') end
        if p.gamma=='pq' or p.gamma=='hlg' or (p['max-cll'] or 0)>0 then
            if p['min-luma'] and p['max-luma'] then row('母版亮度',string.format('%.2g–%.0f cd/m²',p['min-luma'],p['max-luma'])) end
            if (p['max-cll'] or 0)>0 then row('最大内容亮度',p['max-cll']..' cd/m²') end
            if (p['max-fall'] or 0)>0 then row('最大平均亮度',p['max-fall']..' cd/m²') end
        end
    end
    for i,t in ipairs(audios) do
        section(#audios>1 and ('音轨 '..i) or '音频')
        codec(t)
        local p=t.selected and mp.get_property_native('audio-params') or {};p=p or {}
        row('声道',t['demux-channel-count'] or p['channel-count'])
        row('声道布局',t['demux-channels'] or p.channels)
        local rate=t['demux-samplerate'] or p.samplerate
        if rate then row('采样率',rate..' Hz') end
    end
    if #subs>0 then
        section('字幕')
        for i,t in ipairs(subs) do row('字幕 '..i,table.concat({t.lang or '未标注语言',t.title or t.codec or '未知格式',t.external and '外挂' or '内嵌'},' · ')) end
    end
    local chapters=mp.get_property_native('chapter-list') or {}
    if #chapters>0 then
        section('章节')
        row('章节数量',#chapters)
        for i,c in ipairs(chapters) do
            row(string.format('%02d:%02d:%02d',math.floor(c.time/3600),math.floor(c.time/60)%60,math.floor(c.time)%60),c.title or ('章节 '..i))
        end
    end
    local tags={{'artist','作者'},{'album','专辑'},{'genre','类别'},{'copyright','版权'},{'comment','备注'}}
    local any=false
    for _,tag in ipairs(tags) do
        if normalized[tag[1]] then if not any then section('标签');any=true end;row(tag[2],normalized[tag[1]]) end
    end
    section('位置');row(file and '本地路径' or '来源地址',path)
    return sections
end
return M
