"""Regenerate shell extensions from this mpv build and its configured additions."""
import json,re,subprocess
from pathlib import Path
root=Path(__file__).resolve().parents[2]
options=subprocess.check_output([str(root/'mpv.com'),'--no-config','--list-options'],text=True)
config=(root/'portable_config/mpv.conf').read_text(encoding='utf-8')
groups={};used=set()
for kind in ('image','video','audio'):
    base=re.search(r' --'+kind+r'-exts +String list \(default: ([^)]+)\)',options).group(1).split(',')
    for extra in re.findall(r'^'+kind+r'-exts-append=(.+)$',config,re.M):base+=extra.split(',')
    groups[kind]=sorted({x.strip() for x in base}-used);used.update(groups[kind])
Path(__file__).with_name('media-formats.json').write_text(json.dumps(groups,indent=2)+'\n',encoding='utf-8')
print({kind:len(values) for kind,values in groups.items()})
