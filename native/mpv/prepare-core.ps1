param(
    [string]$Msys2 = 'C:\msys64',
    [switch]$InstallDependencies,
    [switch]$AllowDependencyDrift
)
$ErrorActionPreference = 'Stop'
$repo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
$buildRoot = Join-Path $repo 'portable_config/cache/native-build'
$lockPath = Join-Path $PSScriptRoot 'source-lock.json'
$lock = Get-Content -LiteralPath $lockPath -Raw | ConvertFrom-Json
$pacman = Join-Path $Msys2 'usr/bin/pacman.exe'
$python = Join-Path $Msys2 'mingw64/bin/python.exe'
New-Item -ItemType Directory -Path $buildRoot -Force | Out-Null
$savedPath = $env:PATH
try {
    # Package install scripts need mkdir/cp and the MSYS utilities on PATH.
    $env:PATH = (Join-Path $Msys2 'mingw64/bin')+';'+(Join-Path $Msys2 'usr/bin')+';'+$savedPath
    if ($InstallDependencies) {
        $packages = @($lock.direct_packages)
        $packages += 'mingw-w64-x86_64-python-jinja','mingw-w64-x86_64-python-glad','mingw-w64-x86_64-rust'
        & $pacman -S --needed --noconfirm @packages
        if ($LASTEXITCODE) { throw 'Dependency installation failed; no system upgrade was requested.' }
    }
    $differences = @()
    $installedVersions = @{}
    $packageNames = @($lock.package_versions.PSObject.Properties.Name)
    foreach ($line in (& $pacman -Q @packageNames 2>$null)) {
        $pair = $line -split ' ',2
        if ($pair.Count -eq 2) { $installedVersions[$pair[0]]=$pair[1] }
    }
    foreach ($item in $lock.package_versions.PSObject.Properties) {
        $actual = $installedVersions[$item.Name]
        if ($actual -ne $item.Value) {
            $differences += [ordered]@{ package=$item.Name; expected=$item.Value; actual=$actual }
        }
    }
    ConvertTo-Json -InputObject @($differences) -Depth 5 | Set-Content -LiteralPath (Join-Path $buildRoot 'dependency-drift.json') -Encoding utf8
    if ($differences.Count -and !$AllowDependencyDrift) {
        throw 'Dependencies differ from source-lock.json; see cache/native-build/dependency-drift.json. Install missing packages or explicitly review drift.'
    }
    @'
import hashlib,json,sys,tarfile,urllib.request,uuid
from pathlib import Path
lock=json.loads(Path(sys.argv[1]).read_text(encoding='utf-8-sig'))
root=Path(sys.argv[2]).resolve()
archive=root/'mpv-source.tar.gz'
target=root/'mpv-source'
marker=root/'mpv-source-manifest.json'
if not archive.exists():
    with urllib.request.urlopen(urllib.request.Request(lock['archive_url'],headers={'User-Agent':'mpv-viewer-build'}),timeout=30) as response:
        data=response.read()
    if hashlib.sha256(data).hexdigest()!=lock['archive_sha256']: raise RuntimeError('Downloaded source hash mismatch')
    archive.write_bytes(data)
if hashlib.sha256(archive.read_bytes()).hexdigest()!=lock['archive_sha256']: raise RuntimeError('Cached source hash mismatch')
if target.exists():
    if not marker.exists(): raise RuntimeError('Existing source has no provenance; refusing overwrite')
    found=json.loads(marker.read_text(encoding='utf-8-sig'))
    if found['commit']!=lock['commit'] or found['archive_sha256']!=lock['archive_sha256']: raise RuntimeError('Existing source has a different pin')
else:
    stage=root/('.source-extract-'+uuid.uuid4().hex)
    prefix='mpv-'+lock['commit']
    with tarfile.open(archive) as package:
        for member in package.getmembers():
            path=Path(member.name)
            if not path.parts or path.parts[0]!=prefix or not (member.isfile() or member.isdir()): raise RuntimeError('Unexpected archive entry')
            (stage/path).resolve().relative_to(stage)
        package.extractall(stage,filter='data')
    source=stage/prefix
    source.resolve().relative_to(root);target.resolve().relative_to(root)
    source.rename(target);stage.rmdir()
    marker.write_text(json.dumps({key:lock[key] for key in ('repository','commit','archive_url','archive_sha256')},indent=2),encoding='utf8')
print(json.dumps({'source':str(target),'commit':lock['commit'],'archive_sha256':lock['archive_sha256']}))
'@ | & $python -X utf8 - $lockPath $buildRoot
    if ($LASTEXITCODE) { throw 'Source preparation failed' }
} finally { $env:PATH = $savedPath }
