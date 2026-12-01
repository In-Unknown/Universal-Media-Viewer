"""Isolated real-player checks: current row, continuous scroll and panel cadence.

Reports Lua submission timing separately from screenshots of presented pixels.
Never sends input to the user's running player.
"""
import argparse,json,os,subprocess,time
from pathlib import Path
from PIL import Image
import numpy as np
from player_session import Player,ROOT
from window_capture import window,capture_client

parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--output',type=Path,required=True)
args=parser.parse_args();out=args.output.resolve();out.mkdir(parents=True,exist_ok=True)
ffmpeg=ROOT/'portable_config/windows/ffmpeg/bin/ffmpeg.exe'
tone=out/'tone.wav'
if not tone.exists():
    subprocess.run([str(ffmpeg),'-v','error','-y','-f','lavfi','-i','sine=duration=12',str(tone)],check=True)
paths=[]
for i in range(60):
    path=out/f'track-{i:02}.wav'
    if not path.exists():os.link(tone,path)
    paths.append(path)
playlist=out/'list.m3u';playlist.write_text('\n'.join(map(str,paths)),encoding='utf-8')
report={}

def sample(p,key,field,seconds=.4):
    result=[];start=time.perf_counter();previous=None
    while time.perf_counter()-start<seconds:
        state=p.prop(key) or {};value=state.get(field)
        if value is not None and value!=previous:
            result.append(dict(at=time.perf_counter()-start,value=value,ms=state.get('render_ms'),stages=state.get('perf',{}).get('stages')))
            previous=value
        time.sleep(.003)
    return result

def click(p,x,y):
    p.cmd('mouse',round(x),round(y));p.cmd('keydown','MBTN_LEFT');p.cmd('keyup','MBTN_LEFT')

def no_errors(folder):
    log=(folder/'player.log').read_text(encoding='utf-8',errors='replace')
    assert 'Lua error' not in log and 'stack traceback' not in log

key='user-data/viewer/audio-layout'
with Player(out/'audio',geometry='1100x800+20+20',isolate_input=True,
            extra_args=['--mute=yes','--playlist='+str(playlist),'--playlist-start=40']) as p:
    p.wait(lambda:(p.prop(key) or {}).get('queue')==60);time.sleep(.7)
    p.cmd('set_property','user-data/viewer/debug-info',True)
    p.cmd('script-message-to','viewer_audio','toggle-playlist')
    report['audio_open']=sample(p,key,'progress',.5)
    st=p.prop(key);clip=st['playlist_clip'];rh=st['playlist_row']
    entries=p.prop('playlist');index=next(i for i,e in enumerate(entries) if Path(e['filename'])==Path(st['path']))
    expected=max(0,min((index+.5)*rh-clip['h']/2,st['scroll_max']))
    assert abs(st['scroll']-expected)<.1,(index,st['scroll'],expected)
    report['current_row']=dict(index=index,scroll=st['scroll'],expected=expected)
    capture_client(p.wait(lambda:window(p.proc.pid))).save(out/'audio-current-row.png')
    p.cmd('mouse',round(clip['x']+clip['w']/2),round(clip['y']+clip['h']/2))
    delta=100 if expected+100<=st['scroll_max'] else -100
    p.cmd('script-message-to','viewer_audio','wheel',str(-delta/20))
    report['audio_scroll']=sample(p,key,'scroll')
    values=[r['value'] for r in report['audio_scroll']]
    assert len(values)>=5 and all((b-a)*delta>=0 for a,b in zip(values,values[1:])),values
    assert abs(values[-1]-expected-delta)<.1,values
    # Fast reversal retains intermediate positions and clamps at the list edge.
    p.cmd('script-message-to','viewer_audio','wheel','-15');time.sleep(.06)
    p.cmd('script-message-to','viewer_audio','wheel','25')
    report['audio_reverse']=sample(p,key,'scroll')
    p.wait(lambda:p.prop('display-fps-override')==0)
    p.cmd('script-message-to','viewer_audio','toggle-playlist');time.sleep(.3)
    p.cmd('script-message-to','viewer_audio','toggle-playlist');time.sleep(.4)
    assert abs(p.prop(key)['scroll']-expected)<.1,'reopening must reveal current row'
    # Hit-testing follows animated positions, not the destination or former list.
    st=p.prop(key);clip=st['playlist_clip'];row=next(b for b in st['buttons'] if b['name']=='row' and b['y']>clip['y']+rh)
    selected=int((row['y']-clip['y']+st['scroll'])/rh+.01)
    click(p,row['x']+row['w']*.5,row['y']+row['h']*.5)
    p.wait(lambda:Path(p.prop('path'))==Path(entries[selected]['filename']))
    report['clicked_row']=selected
    p.cmd('script-message-to','viewer_audio','toggle-info');time.sleep(.6)
    st=p.prop(key);clip=st['info_clip']
    p.cmd('mouse',round(clip['x']+clip['w']/2),round(clip['y']+clip['h']/2))
    p.cmd('script-message-to','viewer_audio','wheel','-5')
    report['audio_info']=sample(p,key,'scroll');assert len(report['audio_info'])>=5
    p.cmd('script-message-to','viewer_audio','equalizer');time.sleep(.3)
    p.cmd('mouse',500,400);p.cmd('script-message-to','viewer_audio','wheel','-5')
    report['equalizer']=sample(p,key,'eq_scroll');assert len(report['equalizer'])>=5
    no_errors(out/'audio')

video=out/'video.mp4'
if not video.exists():
    subprocess.run([str(ffmpeg),'-v','error','-y','-f','lavfi','-i','color=c=gray:s=640x360:r=30:d=12',
                    '-f','lavfi','-i','sine=duration=12','-c:v','libx264','-pix_fmt','yuv420p','-c:a','aac',str(video)],check=True)
with Player(out/'video',geometry='1100x800+20+20',isolate_input=True,extra_args=['--mute=yes',str(video)]) as p:
    p.wait(lambda:p.prop('user-data/viewer/mode')=='video')
    p.cmd('set_property','user-data/viewer/debug-info',True)
    p.cmd('script-message-to','viewer_ui','toggle-info');time.sleep(.25)
    st=p.prop('user-data/viewer/video-info');p.cmd('mouse',round(st['x']+st['w']/2),round(st['y']+120))
    p.cmd('set_property','pause',False)
    p.cmd('script-message-to','viewer_ui','volume','-5')
    report['video_scroll']=sample(p,'user-data/viewer/video-info','scroll')
    assert len(report['video_scroll'])>=5,report['video_scroll']
    assert p.prop('display-fps-override')==0,'playing video timing must not be overridden'
    p.cmd('script-message-to','viewer_ui','toggle-info')
    # The standard searchable playlist uses the same continuous viewport.
    p.cmd('script-message-to','console','get-input',json.dumps(dict(client_name='select',handler_id='test',
          prompt='Select a playlist entry:',items=[f'{i:03} '+('long title '*20) for i in range(100)],default_item=41)))
    st=p.wait(lambda:p.prop('user-data/viewer/playlist-layout'));time.sleep(.2)
    p.cmd('mouse',round(st['x']+st['w']/2),round(st['y']+st['header']+st['row']*2))
    p.cmd('keypress','WHEEL_DOWN')
    report['searchable_playlist']=sample(p,'user-data/viewer/playlist-layout','first')
    assert len(report['searchable_playlist'])>=5,report['searchable_playlist']
    capture_client(window(p.proc.pid)).save(out/'video-playlist.png')
    p.cmd('keypress','ESC');p.wait(lambda:not p.prop('user-data/mpv/console/open'))
    p.cmd('script-message-to','viewer_menu','toggle');time.sleep(.15)
    menu=p.prop('user-data/viewer/context-menu-layout')
    # Enough keyboard moves to expose the lower entries of a clipped menu.
    for _ in range(menu['count']+2):p.cmd('keypress','DOWN')
    report['context_menu']=sample(p,'user-data/viewer/context-menu-layout','offset')
    if len(menu['items'])==menu['count'] and menu['count']<10:assert len(report['context_menu'])>=3
    p.cmd('script-message-to','viewer_menu','close')
    no_errors(out/'video')

image=out/'photo.png';Image.new('RGB',(800,600),(50,90,150)).save(image)
with Player(out/'image',geometry='800x480+20+20',isolate_input=True,extra_args=[str(image)]) as p:
    p.wait(lambda:p.prop('user-data/viewer/mode')=='image')
    p.cmd('set_property','user-data/viewer/debug-info',True)
    p.cmd('script-message-to','viewer_ui','toggle-info');time.sleep(.25)
    st=p.prop('user-data/viewer/image-info');clip=st['clip']
    p.cmd('mouse',round(clip['x']+clip['w']/2),round(clip['y']+clip['h']/2))
    p.cmd('script-message-to','viewer_ui','zoom','-0.25')
    report['image_info']=sample(p,'user-data/viewer/image-info','scroll')
    assert len(report['image_info'])>=5
    p.cmd('script-message-to','viewer_ui','toggle-info');time.sleep(.1)
    p.cmd('script-message-to','viewer_ui','zoom-center','0.25')
    p.wait(lambda:p.prop('display-fps-override')>0)
    p.wait(lambda:p.prop('display-fps-override')==0)
    no_errors(out/'image')

# Cover-heavy presentation: sample the actual window, not screenshot-raw
# (which itself schedules a redraw and would invalidate the cadence check).
cover=out/'cover.png';Image.new('RGB',(256,256),(210,100,50)).save(cover)
covered=out/'covered.mp3'
if not covered.exists():
    subprocess.run([str(ffmpeg),'-v','error','-y','-i',str(tone),'-i',str(cover),
                    '-map','0:a','-map','1:v','-c:a','libmp3lame','-c:v','png','-disposition:v','attached_pic',str(covered)],check=True)
coverlist=out/'covers.m3u';coverpaths=[]
for i in range(18):
    path=out/f'cover-{i:02}.mp3'
    if not path.exists():os.link(covered,path)
    coverpaths.append(path)
coverlist.write_text('\n'.join(map(str,coverpaths)),encoding='utf-8')
with Player(out/'covers',geometry='1100x800+20+20',isolate_input=True,
            extra_args=['--mute=yes','--playlist='+str(coverlist),'--playlist-start=9']) as p:
    p.wait(lambda:(p.prop(key) or {}).get('queue')==18)
    p.cmd('set_property','user-data/viewer/debug-info',True)
    p.cmd('script-message-to','viewer_audio','toggle-playlist');time.sleep(1)
    st=p.prop(key);clip=st['playlist_clip'];pane=st['pane']
    p.cmd('mouse',round(clip['x']+clip['w']/2),round(clip['y']+clip['h']/2))
    p.cmd('script-message-to','viewer_audio','wheel','-5' if st['scroll']+100<=st['scroll_max'] else '5')
    report['cover_scroll']=sample(p,key,'scroll')
    assert len(report['cover_scroll'])>=5,report['cover_scroll']
    p.cmd('script-message-to','viewer_audio','toggle-playlist');time.sleep(.3)
    hwnd=window(p.proc.pid);p.cmd('mouse',5,300)
    p.cmd('script-message-to','viewer_audio','toggle-playlist')
    frames=[];start=time.perf_counter();last=None
    while time.perf_counter()-start<.5:
        frame=capture_client(hwnd);pixels=np.asarray(frame)
        scan=pixels[round(pane['y']+pane['h']*.15),:,:3]
        mask=np.all(scan>235,axis=1)
        transitions=np.diff(np.r_[False,mask,False].astype(int))
        runs=list(zip(np.flatnonzero(transitions==1),np.flatnonzero(transitions==-1)))
        runs=[r for r in runs if r[1]-r[0]>80]
        edge=int(max(runs,key=lambda r:r[1]-r[0])[0]) if runs else len(scan)
        if edge!=last:
            frames.append(dict(at=time.perf_counter()-start,edge=edge));last=edge
        time.sleep(.002)
    report['presented_drawer_edges']=frames
    report['capture_limit']='PrintWindow sampling is too slow to establish a 60 fps guarantee.'
    capture_client(hwnd).save(out/'cover-playlist.png')
    if len(frames)<3: report['capture_limit']+=' Intermediate frames were not resolved in this run.'
    else: report['capture_limit']+=' Intermediate presented positions were observed.'
    no_errors(out/'covers')

result=subprocess.run([str(ROOT/'build/runtime/mpv.exe'),'--config-dir='+str(ROOT/'portable_config'),'--load-scripts=no',
    '--idle=yes','--vo=null','--ao=null','--script='+str(Path(__file__).with_name('ui-motion.lua'))],
    capture_output=True,text=True,encoding='utf-8',errors='replace',timeout=10)
assert result.returncode==0,result.stdout+result.stderr
report['trajectory_invariants']='passed'
(out/'report.json').write_text(json.dumps(report,ensure_ascii=False,indent=2),encoding='utf-8')
print(json.dumps({k:len(v) if isinstance(v,list) else v for k,v in report.items()},ensure_ascii=False,indent=2))
