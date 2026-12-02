$ErrorActionPreference = 'Stop'
$compiler = 'C:/msys64/mingw64/bin/g++.exe'
$resource=Join-Path ([IO.Path]::GetTempPath()) ('umv-taskbar-'+[guid]::NewGuid()+'.o')
Push-Location $PSScriptRoot
try {
& 'C:/msys64/mingw64/bin/windres.exe' viewer-taskbar-icons.rc -O coff -o $resource
if ($LASTEXITCODE) { throw 'Taskbar icon resource compilation failed' }
& $compiler -std=c++17 -O2 -shared -static -static-libgcc -static-libstdc++ '-Wl,--kill-at' `
    (Join-Path $PSScriptRoot 'viewer-taskbar-group.cpp') `
    -o (Join-Path $PSScriptRoot 'viewer-taskbar-group-v3.dll') `
    $resource -lole32 -lshell32 -lshlwapi -lpropsys -loleacc -loleaut32 -lgdi32 -luuid
if ($LASTEXITCODE -ne 0) { throw 'Taskbar group helper build failed' }
} finally {
    Pop-Location
    if (Test-Path -LiteralPath $resource) { Remove-Item -LiteralPath $resource }
}
