"""Regenerate shell extensions from this mpv build and its configured additions."""
import json,subprocess
from pathlib import Path
root=Path(__file__).resolve().parents[2]
options=subprocess.check_output([
    str(root/'mpv.exe'),'--config-dir='+str(root/'portable_config'),
    '--load-scripts=no','--script='+str(Path(__file__).with_name('export-media-formats.lua')),
    '--idle=yes','--vo=null','--ao=null','--force-window=no','--terminal=yes',
],text=True,encoding='utf-8',timeout=20,creationflags=subprocess.CREATE_NO_WINDOW)
records=[line.split('VIEWER_FORMATS=',1)[1] for line in options.splitlines() if 'VIEWER_FORMATS=' in line]
if len(records)!=1:raise RuntimeError('Could not read effective mpv format lists: '+options)
effective=json.loads(records[0])
groups={};used=set()
for kind in ('image','video','audio'):
    base=effective[kind]
    groups[kind]=sorted({x.strip() for x in base}-used);used.update(groups[kind])
Path(__file__).with_name('media-formats.json').write_text(json.dumps(groups,indent=2)+'\n',encoding='utf-8')
print({kind:len(values) for kind,values in groups.items()})
