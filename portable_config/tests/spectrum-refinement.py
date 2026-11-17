"""Shared chart integration: lyrics filtering, audio/video axes, silence, zoom."""
import json, subprocess, time
from PIL import Image
from player_session import Player, ROOT

out=ROOT/'portable_config/cache/spectrum-refinement/final'
out.mkdir(parents=True,exist_ok=True)
video=ROOT/'portable_config/cache/player-controls/video.mp4'
audio=out/'lyrics-tone.mp3'
subprocess.run(['ffmpeg','-v','error','-y','-f','lavfi','-i','sine=duration=12','-c:a','libmp3lame',str(audio)],check=True,timeout=15)
audio.with_suffix('.lrc').write_text('{"t":0,"c":[{"tx":"作词："}]}\n[00:00.00]{"t":1000,"c":[broken\n[00:00.00]正常歌词\n[00:02.00]Second line\n',encoding='utf-8')
subprocess.run(['ffmpeg','-v','error','-y','-f','lavfi','-i','anullsrc=r=48000:cl=stereo:d=4',str(out/'silence.wav')],check=True,timeout=15)
subprocess.run(['ffmpeg','-v','error','-y','-i',str(video),'-an','-c:v','copy',str(out/'no-audio.mp4')],check=True,timeout=15)
Image.new('RGB',(480,180),(30,100,220)).save(out.parent/'blue.png')
reports=[]
with Player(out) as p:
    for name,kind,file in [('audio','audio',audio),('video','video',video),('silence','audio',out/'silence.wav'),('no-audio','video',out/'no-audio.mp4')]:
        p.cmd('loadfile',str(file));p.wait(lambda:p.prop('user-data/viewer/mode')==kind)
        if kind=='audio':
            p.wait(lambda:(p.prop('user-data/viewer/audio-layout') or {}).get('title')==file.stem)
            if name=='audio':
                assert p.prop('user-data/viewer/audio-layout')['lyric_count']==2,'Serialized metadata leaked into lyrics'
            if p.prop('user-data/viewer/audio-layout').get('target')!='info':p.cmd('script-message-to','viewer_audio','toggle-info')
            p.wait(lambda:p.prop('user-data/viewer/audio-layout').get('progress')==1)
        elif not p.prop('user-data/viewer/info-visible'):
            p.cmd('script-message-to','viewer_ui','toggle-info')
        def status():
            return ((p.prop('user-data/viewer/audio-layout') or {}).get('spectrum_window') if kind=='audio' else p.prop('user-data/viewer/video-spectrum-status')) or {}
        p.wait(lambda:status().get('ready',0)>0 or status().get('has_audio')==False)
        time.sleep(.2)
        if kind=='video':
            before=status()['duration'];p.cmd('script-message-to','viewer_video_spectrum','wheel','1')
            p.wait(lambda:status()['duration']==before-2)
        if name=='no-audio':assert status()['running']==0 and status()['errors']==0
        b=p.prop('user-data/viewer/audio-layout')['spectrum_bounds'] if kind=='audio' else p.prop('user-data/viewer/video-spectrum')
        p.cmd('screenshot-to-file',str(out/(name+'.png')),'window')
        im=Image.open(out/(name+'.png')).convert('RGB')
        crop=im.crop((int(b['x']),int(b['y']),int(b['x']+b['w']),int(b['y']+b['h'])))
        crop.save(out/(name+'-chart.png'))
        if name in ['silence','no-audio']:
            for fraction in [.28,.78]:
                row=[crop.getpixel((x,int(crop.height*fraction))) for x in range(int(crop.width*.62),int(crop.width*.9))]
                assert sum(20<r<70 and abs(r-g)<2 and abs(g-blue)<2 for r,g,blue in row)>len(row)*.2,'Hatch missing in one track'
        else:
            colors=crop.crop((int(crop.width*.55),int(crop.height*.6),int(crop.width*.65),int(crop.height*.8)))
            assert sum(r>150 and blue>100 and r>g*1.15 for r,g,blue in colors.getdata())>20,'RMS missing'
        reports.append({'name':name,'bounds':b,'status':status()})
    assert 'Lua error' not in (out/'player.log').read_text(encoding='utf-8',errors='replace')
(out/'report.json').write_text(json.dumps(reports,ensure_ascii=False,indent=2),encoding='utf-8')
print('PASS real lyrics filtering; shared audio/video charts; video zoom; silence/no-audio hatching')
