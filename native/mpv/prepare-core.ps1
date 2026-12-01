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
    $source = Join-Path $repo 'src/core'
    if (!(Test-Path -LiteralPath (Join-Path $source 'meson.build'))) { throw 'Tracked core source is missing; restore src/core from Git.' }
    Write-Output "Core source: $source"
} finally { $env:PATH = $savedPath }
