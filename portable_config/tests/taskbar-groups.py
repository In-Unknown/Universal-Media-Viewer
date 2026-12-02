"""Inspect real Shell properties and HICON pixels across six independent players."""
import ctypes as c,json,struct,subprocess,time,uuid,sys,shutil
from contextlib import ExitStack,contextmanager
from ctypes import wintypes as wt
from PIL import Image,ImageDraw,ImageGrab
from player_session import Player,ROOT
from window_capture import window

u,g,shell,ole=c.WinDLL('user32'),c.WinDLL('gdi32'),c.OleDLL('shell32'),c.OleDLL('ole32')
class GUID(c.Structure):_fields_=[('data',c.c_ubyte*16)]
def guid(text):return GUID((c.c_ubyte*16).from_buffer_copy(uuid.UUID(text).bytes_le))
class KEY(c.Structure):_fields_=[('fmtid',GUID),('pid',wt.DWORD)]
fmt=guid('9f4c2855-9f79-4b39-a8d0-e1d42de1d5f3')
iid=guid('886d8eeb-8cf2-4446-8d02-cdba1dbdcf99')
shell.SHGetPropertyStoreForWindow.argtypes=[wt.HWND,c.POINTER(GUID),c.POINTER(c.c_void_p)]
ole.CoInitialize(None)
ole.PropVariantClear.argtypes=[c.c_void_p]
def properties(w):
    obj=c.c_void_p();assert shell.SHGetPropertyStoreForWindow(w,c.byref(iid),c.byref(obj))==0
    table=c.cast(obj,c.POINTER(c.POINTER(c.c_void_p))).contents
    get=c.WINFUNCTYPE(c.c_long,c.c_void_p,c.POINTER(KEY),c.c_void_p)(table[5])
    result={}
    try:
        for name,pid in [('app_id',5),('icon',3),('command',2),('name',4)]:
            v=c.create_string_buffer(24);assert get(obj,c.byref(KEY(fmt,pid)),v)==0
            vt=c.c_ushort.from_buffer(v).value
            result[name]=c.wstring_at(c.c_void_p.from_buffer(v,8).value) if vt==31 else None
            ole.PropVariantClear(v)
    finally:c.WINFUNCTYPE(c.c_ulong,c.c_void_p)(table[2])(obj)
    return result
def set_test_property(w,pid,text):
    obj=c.c_void_p();assert shell.SHGetPropertyStoreForWindow(w,c.byref(iid),c.byref(obj))==0
    table=c.cast(obj,c.POINTER(c.POINTER(c.c_void_p))).contents
    put=c.WINFUNCTYPE(c.c_long,c.c_void_p,c.POINTER(KEY),c.c_void_p)(table[6])
    v=c.create_string_buffer(24);c.c_ushort.from_buffer(v).value=31
    value=c.create_unicode_buffer(text);c.c_void_p.from_buffer(v,8).value=c.addressof(value)
    try:assert put(obj,c.byref(KEY(fmt,pid)),v)==0
    finally:c.WINFUNCTYPE(c.c_ulong,c.c_void_p)(table[2])(obj)
u.SendMessageTimeoutW.argtypes=[wt.HWND,wt.UINT,c.c_size_t,c.c_ssize_t,wt.UINT,wt.UINT,c.POINTER(c.c_size_t)]
u.LoadImageW.argtypes=[c.c_void_p,wt.LPCWSTR,wt.UINT,c.c_int,c.c_int,wt.UINT];u.LoadImageW.restype=c.c_void_p
u.DestroyIcon.argtypes=[c.c_void_p]
u.DrawIconEx.argtypes=[c.c_void_p,c.c_int,c.c_int,c.c_void_p,c.c_int,c.c_int,wt.UINT,c.c_void_p,wt.UINT]
g.CreateCompatibleDC.argtypes=[c.c_void_p];g.CreateCompatibleDC.restype=c.c_void_p
g.CreateDIBSection.argtypes=[c.c_void_p,c.c_void_p,wt.UINT,c.POINTER(c.c_void_p),c.c_void_p,wt.DWORD];g.CreateDIBSection.restype=c.c_void_p
g.SelectObject.argtypes=[c.c_void_p,c.c_void_p];g.SelectObject.restype=c.c_void_p
g.DeleteObject.argtypes=[c.c_void_p];g.DeleteDC.argtypes=[c.c_void_p]
def icon_image(handle,size):
    dc=g.CreateCompatibleDC(None);bits=c.c_void_p()
    header=c.create_string_buffer(struct.pack('<IiiHHIIiiII',40,size,-size,1,32,0,size*size*4,0,0,0,0))
    bitmap=g.CreateDIBSection(dc,header,0,c.byref(bits),None,0);assert bitmap
    previous=g.SelectObject(dc,bitmap)
    try:
        c.memset(bits,32,size*size*4)
        assert u.DrawIconEx(dc,0,0,handle,size,size,0,None,3)
        return Image.frombytes('RGB',(size,size),c.string_at(bits,size*size*4),'raw','BGRX')
    finally:g.SelectObject(dc,previous);g.DeleteObject(bitmap);g.DeleteDC(dc)
def shown_icon(w,kind):
    result=c.c_size_t();assert u.SendMessageTimeoutW(w,0x7f,kind,0,2,500,c.byref(result))
    return result.value
named='--names' in sys.argv
out=ROOT/'portable_config/cache'/('taskbar-names' if named else 'taskbar-groups');out.mkdir(parents=True,exist_ok=True)
if named:
    probe_source=ROOT/'portable_config/tests/taskbar-accessibility.cpp'
    probe=ROOT/'portable_config/cache/taskbar-accessibility.exe'
    if not probe.exists() or probe.stat().st_mtime<probe_source.stat().st_mtime:
        subprocess.run(['C:/msys64/mingw64/bin/g++.exe','-std=c++17','-O2','-static',str(probe_source),'-o',str(probe),
                        '-loleacc','-lole32','-loleaut32','-luuid'],check=True,timeout=30)
media=ROOT/'portable_config/cache/media-compatibility'
audio_mp4=out/'audio-only.mp4'
subprocess.run(['ffmpeg','-v','error','-y','-i',str(media/'audio.mp3'),'-c:a','aac',str(audio_mp4)],check=True,timeout=15)
files={'video':media/'legacy-mpeg4.avi','audio':media/'cover.mp3','image':media/'progressive.jfif'}
second_files=dict(files)
if named:
    for kind,names in {'video':['山海漫游.avi','夜色中的城市与星空.avi'],
                       'audio':['晨光.mp3','晚风轻轻吹过长长的街道.mp3'],
                       'image':['山川.jfif','星空下的花园与远方群山.jfif']}.items():
        for name in names:shutil.copyfile(files[kind],out/name)
        files[kind]=out/names[0];second_files[kind]=out/names[1]
report={};tiles=[]
def group_resource(kind):
    resource={'video':101,'audio':102,'image':103}[kind]
    return str(ROOT/'portable_config/windows/viewer-taskbar-group-v3.dll')+',-'+str(resource)
def state(p):return p.prop('user-data/viewer/taskbar-thumbnail') or {}
def wait_kind(p,kind):
    return p.wait(lambda:state(p) if state(p).get('kind')==kind and state(p).get('family_id')=='mpv.Viewer.'+kind.title() else None)
def wait_names(p,full):
    def check():
        value=p.prop('user-data/viewer/taskbar-label') or {}
        return value if value.get('full')==full and properties(window(p.proc.pid))['name']==value.get('label') else None
    return p.wait(check)
def taskbar_capture(name):
    u.FindWindowW.argtypes=[wt.LPCWSTR,wt.LPCWSTR];u.FindWindowW.restype=wt.HWND
    u.GetWindowRect.argtypes=[wt.HWND,c.POINTER(wt.RECT)]
    tray=u.FindWindowW('Shell_TrayWnd',None);r=wt.RECT()
    if tray and u.GetWindowRect(tray,c.byref(r)):
        ImageGrab.grab(bbox=(r.left,r.top,r.right,r.bottom),all_screens=True).save(out/name)
@contextmanager
def taskbar_pressure():
    # Tiny native windows create taskbar width pressure without extra decoders.
    # Their independent test identities never enter the media-name aggregation.
    helper=c.CDLL(str(ROOT/'portable_config/windows/viewer-taskbar-group-v3.dll'))
    helper.viewer_taskbar_identity.argtypes=[wt.HWND,c.c_int,wt.LPCWSTR]
    u.CreateWindowExW.argtypes=[wt.DWORD,wt.LPCWSTR,wt.LPCWSTR,wt.DWORD,c.c_int,c.c_int,c.c_int,c.c_int,wt.HWND,c.c_void_p,c.c_void_p,c.c_void_p]
    u.CreateWindowExW.restype=wt.HWND
    u.ShowWindow.argtypes=[wt.HWND,c.c_int];u.DestroyWindow.argtypes=[wt.HWND]
    u.PeekMessageW.argtypes=[c.POINTER(wt.MSG),wt.HWND,wt.UINT,wt.UINT,wt.UINT]
    u.TranslateMessage.argtypes=[c.POINTER(wt.MSG)];u.DispatchMessageW.argtypes=[c.POINTER(wt.MSG)]
    windows=[]
    try:
        for n in range(8):
            w=u.CreateWindowExW(0x08040000,'STATIC','Taskbar width probe '+str(n),0x00cf0000,6000,0,160,120,None,None,None,None)
            assert w;windows.append(w)
            assert helper.viewer_taskbar_identity(w,1,str(ROOT/'portable_config/icons/groups/video.ico')+',0')==0
            set_test_property(w,4,'Width probe '+str(n))
            set_test_property(w,5,'mpv.Test.WidthProbe.'+str(n))
            u.ShowWindow(w,4)
        deadline=time.monotonic()+1.5;msg=wt.MSG()
        while time.monotonic()<deadline:
            while u.PeekMessageW(c.byref(msg),None,0,0,1):
                u.TranslateMessage(c.byref(msg));u.DispatchMessageW(c.byref(msg))
            time.sleep(.02)
        yield
    finally:
        for w in windows:u.DestroyWindow(w)
with ExitStack() as stack:
    players={};solo={}
    for kind,path in files.items():
        p=stack.enter_context(Player(out/(kind+'-1')));players[kind]=[p]
        p.cmd('loadfile',str(path));p.wait(lambda:state(p).get('kind')==kind and state(p).get('source') in ['content','cover'])
        v=wait_kind(p,kind)
        actual=properties(window(p.proc.pid));assert actual['app_id']=='mpv.Viewer.'+kind.title(),actual
        solo[kind]=(shown_icon(window(p.proc.pid),0),shown_icon(window(p.proc.pid),1))
    report['singletons']={k:properties(window(v[0].proc.pid)) for k,v in players.items()}
    for kind,path in files.items():
        p=stack.enter_context(Player(out/(kind+'-2')));players[kind].append(p);p.cmd('loadfile',str(second_files[kind]))
        for member in players[kind]:
            v=wait_kind(member,kind)
            actual=properties(window(member.proc.pid))
            assert actual['app_id']=='mpv.Viewer.'+kind.title(),actual
            assert actual['icon']==group_resource(kind),actual
            assert actual['command'] and actual['name']
            for index,label in [(0,'small'),(1,'large')]:
                size=v[label+'_size'];handle=shown_icon(window(member.proc.pid),index)
                assert handle==int(v[label].removesuffix('ULL'))
                expected=u.LoadImageW(None,str(ROOT/'portable_config/icons/groups'/(kind+'.ico')),1,size,size,0x10)
                try:
                    group_image=icon_image(expected,size)
                    assert icon_image(handle,size).tobytes()!=group_image.tobytes(),'Per-file cover was replaced by the group icon'
                    if member==players[kind][0] and index==1:tiles.append((kind,group_image))
                finally:u.DestroyIcon(expected)
    report['groups']={k:[state(p) for p in v] for k,v in players.items()}
    time.sleep(1);taskbar_capture('taskbar-uncombined.png')
    if named:
        report['accessible_before']=subprocess.run([str(ROOT/'portable_config/cache/taskbar-accessibility.exe')],capture_output=True,timeout=5).stdout.decode('utf-8')
    # Exercise Windows' existing "combine when full" setting without changing it.
    with taskbar_pressure():
        time.sleep(6);taskbar_capture('taskbar-combined.png')
        if named:
            report['names']={}
            for kind,members in players.items():
                expected=files[kind].name+'、'+second_files[kind].name+'等'+{'video':'视频','audio':'音频','image':'图片'}[kind]
                values=[wait_names(p,expected) for p in members]
                assert all(v['label'].endswith(('等','等视频','等音频','等图片')) for v in values)
                assert all(not v['label'].startswith('mpv ') for v in values)
                assert len({properties(window(p.proc.pid))['app_id'] for p in members})==1
                report['names'][kind]=values
            stable={kind:properties(window(members[0].proc.pid))['app_id'] for kind,members in players.items()}
            time.sleep(2)
            assert stable=={kind:properties(window(members[0].proc.pid))['app_id'] for kind,members in players.items()},'Caption identity is oscillating'
        taskbar_capture('taskbar-combined.png')
        if named:
            report['accessible_after']=subprocess.run([str(ROOT/'portable_config/cache/taskbar-accessibility.exe')],capture_output=True,timeout=5).stdout.decode('utf-8')
            for kind,members in players.items():
                label=properties(window(members[0].proc.pid))['name']
                assert label+' - 2 个运行窗口' in report['accessible_after'],(kind,label,report['accessible_after'])
    # The extension says video, but actual audio-only streams must join Audio.
    changing=players['video'][1];changing.cmd('loadfile',str(audio_mp4))
    wait_kind(changing,'audio')
    assert properties(window(changing.proc.pid))['app_id']=='mpv.Viewer.Audio'
    if named:
        wait_names(players['video'][0],files['video'].name)
        wait_names(players['audio'][0],files['audio'].name+'、'+second_files['audio'].name+'、'+audio_mp4.name+'等音频')
    assert tuple(shown_icon(window(players['video'][0].proc.pid),i) for i in [0,1])==solo['video']
    report['audio_mp4']=state(changing)
    changing.close();changing.connection=None
    for kind in ['audio','image']:
        players[kind][1].close();players[kind][1].connection=None
    for kind,members in players.items():
        p=members[0];v=wait_kind(p,kind)
        assert v['source'] in ['content','cover']
        assert properties(window(p.proc.pid))['icon']==group_resource(kind)
        assert tuple(shown_icon(window(p.proc.pid),i) for i in [0,1])==solo[kind],kind
        if named:wait_names(p,files[kind].name)
    report['restored']={k:state(v[0]) for k,v in players.items()}
    for members in players.values():
        for p in members:
            log=(p.out/'player.log').read_text(encoding='utf-8',errors='replace')
            assert 'Lua error' not in log and 'Taskbar identity failed' not in log and 'Taskbar group icon failed' not in log
sheet=Image.new('RGB',(330,120),'#202020');draw=ImageDraw.Draw(sheet)
for i,(kind,im) in enumerate(tiles):
    sheet.paste(im,(i*110+23,30));draw.text((i*110+25,8),kind,fill='white')
sheet.save(out/'actual-group-icons.png')
(out/'report.json').write_text(json.dumps(report,indent=2,ensure_ascii=False),encoding='utf-8')
print('PASS native Shell IDs and group icon metadata, per-file covers retained, actual audio MP4 classification; expanded/full taskbar captures ready')
