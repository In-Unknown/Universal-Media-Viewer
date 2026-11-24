param([string]$Compiler = 'C:\msys64\mingw64\bin\gcc.exe')
$ErrorActionPreference = 'Stop'
$source = Join-Path $PSScriptRoot 'viewer-window-guard.c'
$target = Join-Path $PSScriptRoot 'viewer-window-guard.dll'
& $Compiler -O2 -s -shared -static-libgcc -o $target $source -luser32
if ($LASTEXITCODE -ne 0) { throw 'Window guard build failed' }
