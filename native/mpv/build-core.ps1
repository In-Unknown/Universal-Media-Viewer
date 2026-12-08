param(
    [string]$Msys2 = 'C:\msys64',
    [ValidatePattern('^[a-zA-Z0-9][a-zA-Z0-9_-]*$')][string]$BuildName = 'core-scene-build',
    [int]$Jobs = 8,
    [switch]$AllowDependencyDrift,
    [switch]$SkipCompile,
    [switch]$SkipTests
)
$ErrorActionPreference = 'Stop'
function Get-BuildSha256([string]$File) {
    $stream = [IO.File]::OpenRead($File)
    $hasher = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($hasher.ComputeHash($stream))).Replace('-', '').ToLowerInvariant() }
    finally { $hasher.Dispose(); $stream.Dispose() }
}
$repo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
$buildRoot = Join-Path $repo 'build/native'
New-Item -ItemType Directory -Path $buildRoot -Force | Out-Null
$lock = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'source-lock.json') -Raw | ConvertFrom-Json
& (Join-Path $PSScriptRoot 'prepare-core.ps1') -Msys2 $Msys2 -AllowDependencyDrift:$AllowDependencyDrift
$source = Join-Path $repo 'src/core'
$build = Join-Path $buildRoot $BuildName
$stage = Join-Path $buildRoot ($BuildName+'-runtime')
$bin = Join-Path $Msys2 'mingw64/bin'
$meson = Join-Path $bin 'meson.exe'
$objdump = Join-Path $bin 'objdump.exe'
$savedPath,$savedCC,$savedCXX,$savedPkg = $env:PATH,$env:CC,$env:CXX,$env:PKG_CONFIG_PATH
try {
    $env:PATH = $bin+';'+(Join-Path $Msys2 'usr/bin')+';'+$savedPath
    $env:CC='gcc';$env:CXX='g++'
    $nativeDeps = Join-Path $repo 'portable_config/cache/native-build/deps'
    $usePinnedRenderer = $true
    if ($usePinnedRenderer) {
        & (Join-Path $bin 'python.exe') -X utf8 (Join-Path $PSScriptRoot 'prepare-renderer.py') --msys2 $Msys2
        if ($LASTEXITCODE) { throw 'Pinned renderer preparation failed' }
        & (Join-Path $bin 'python.exe') -X utf8 (Join-Path $PSScriptRoot 'prepare-subtitles.py') --msys2 $Msys2
        if ($LASTEXITCODE) { throw 'Pinned subtitle library preparation failed' }
        $env:PKG_CONFIG_PATH = (Join-Path $nativeDeps 'lib/pkgconfig')+';'+$savedPkg
        $env:PATH = (Join-Path $nativeDeps 'bin')+';'+$env:PATH
    }
    if (!$SkipCompile) {
        $options = @($lock.meson_options)
        if ($usePinnedRenderer) {
            $options = @($options | Where-Object { $_ -ne '-Dsubrandr=disabled' })
            $options += '-Dsubrandr=enabled'
            $options += '--pkg-config-path='+(Join-Path $nativeDeps 'lib/pkgconfig')
        }
        if (Test-Path -LiteralPath (Join-Path $build 'build.ninja')) {
            & $meson setup --reconfigure --clearcache $build $source @options
        } else { & $meson setup $build $source @options }
        if ($LASTEXITCODE) { throw 'mpv core configure failed' }
    }
    $config = Get-Content -LiteralPath (Join-Path $build 'config.h') -Raw
    if ($usePinnedRenderer) {
        $dependencies = Get-Content -Raw -LiteralPath (Join-Path $build 'meson-info/intro-dependencies.json') | ConvertFrom-Json
        $renderer = $dependencies | Where-Object name -eq 'libplacebo'
        if ($renderer.version -ne '7.371.0') { throw 'Meson selected the wrong renderer; refusing build/staging' }
    }
    foreach ($feature in $lock.required_features) {
        $macro = 'HAVE_'+$feature.ToUpperInvariant().Replace('-','_')
        if ($config -notmatch "(?m)^#define $macro 1\s*$") { throw "Required core feature missing: $feature" }
    }
    if (!$SkipCompile) {
        & $meson compile -C $build -j $Jobs
        if ($LASTEXITCODE) { throw 'mpv core compilation failed' }
    }
    if (!$SkipTests) {
        & $meson test -C $build --no-rebuild --print-errorlogs
        if ($LASTEXITCODE) { throw 'mpv core unit tests failed' }
    }
    New-Item -ItemType Directory -Path $stage -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $build 'mpv.exe') -Destination (Join-Path $stage 'mpv.exe')
    # Keep the full debugger image in the build directory, outside the distribution.
    & (Join-Path $bin 'strip.exe') --strip-debug (Join-Path $stage 'mpv.exe')
    if ($LASTEXITCODE) { throw 'Could not strip the staged core debug information' }
    $queue = [Collections.Generic.Queue[string]]::new()
    $queue.Enqueue((Join-Path $stage 'mpv.exe'))
    $seen=@{};$systemImports=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    while ($queue.Count) {
        $binary=$queue.Dequeue()
        foreach ($line in (& $objdump -p $binary)) {
            if ($line -match 'DLL Name:\s+(\S+)') {
                $name=$Matches[1];$dependency=Join-Path $bin $name
                if ($usePinnedRenderer -and (Test-Path -LiteralPath (Join-Path $nativeDeps ('bin/'+$name)))) {
                    $dependency=Join-Path $nativeDeps ('bin/'+$name)
                }
                if (Test-Path -LiteralPath $dependency) {
                    if (!$seen.ContainsKey($name)) {
                        $seen[$name]=$true
                        Copy-Item -LiteralPath $dependency -Destination (Join-Path $stage $name)
                        $queue.Enqueue((Join-Path $stage $name))
                    }
                } else { [void]$systemImports.Add($name) }
            }
        }
        if ($LASTEXITCODE) { throw 'Could not inspect runtime dependency closure' }
    }
    $featuresMatch=[regex]::Match($config,'(?m)^#define FULLCONFIG "([^"]+)"')
    if (!$featuresMatch.Success) { throw 'Generated core feature list missing' }
    $features=@($featuresMatch.Groups[1].Value -split ' ' | Sort-Object -Unique)
    $original=@($lock.production_features)
    $diff=[ordered]@{missing=@($original | Where-Object {$_ -notin $features});added=@($features | Where-Object {$_ -notin $original});same_source_commit=$lock.commit;production_equivalent=$false}
    $diff | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $stage 'feature-diff.json') -Encoding utf8
    $files=@('mpv.exe')+@($seen.Keys | Sort-Object)
    $actualPackages=[ordered]@{}
    $packageNames=@($lock.package_versions.PSObject.Properties.Name)
    foreach ($line in (& (Join-Path $Msys2 'usr/bin/pacman.exe') -Q @packageNames)) {
        $pair=$line -split ' ',2
        if ($pair.Count -eq 2) { $actualPackages[$pair[0]]=$pair[1] }
    }
    if ($LASTEXITCODE) { throw 'Could not record installed build dependencies' }
    $sourceHashes = @'
import hashlib,json,sys
from pathlib import Path
root=Path(sys.argv[1]).resolve(); hashes={}
for p in sorted(root.rglob('*')):
    if p.is_file() and '.git' not in p.relative_to(root).parts:
        hashes[p.relative_to(root).as_posix()]=hashlib.sha256(p.read_bytes()).hexdigest()
serialized=json.dumps(hashes,sort_keys=True,separators=(',',':'))
Path(sys.argv[2]).write_text(serialized,encoding='utf8')
print(hashlib.sha256(serialized.encode()).hexdigest())
'@ | & (Join-Path $bin 'python.exe') -X utf8 - $source (Join-Path $stage 'source-files.json')
    if ($LASTEXITCODE) { throw 'Could not record source tree hashes' }
    $manifest=[ordered]@{
        source_commit=$lock.commit;archive_sha256=$lock.archive_sha256
        source_tree_sha256=$sourceHashes.Trim();source_manifest='source-files.json'
        build_type='debugoptimized';package_versions=$actualPackages
        renderer=if ($usePinnedRenderer) { Get-Content -Raw -LiteralPath (Join-Path $nativeDeps 'renderer-manifest.json') | ConvertFrom-Json } else { $null }
        subtitles=if ($usePinnedRenderer) { Get-Content -Raw -LiteralPath (Join-Path $nativeDeps 'subrandr-manifest.json') | ConvertFrom-Json } else { $null }
        features=$features;system_imports=@($systemImports | Sort-Object)
        files=@($files | ForEach-Object { $f=Get-Item -LiteralPath (Join-Path $stage $_);[ordered]@{name=$_;bytes=$f.Length;sha256=(Get-BuildSha256 $f.FullName)} })
    }
    $manifest | ConvertTo-Json -Depth 7 | Set-Content -LiteralPath (Join-Path $stage 'runtime-manifest.json') -Encoding utf8
    Write-Output "Isolated runtime: $stage"
    Write-Output ('Feature differences: '+($diff | ConvertTo-Json -Compress))
} finally { $env:PATH=$savedPath;$env:CC=$savedCC;$env:CXX=$savedCXX;$env:PKG_CONFIG_PATH=$savedPkg }
