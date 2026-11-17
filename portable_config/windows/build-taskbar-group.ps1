$ErrorActionPreference = 'Stop'
$compiler = 'C:/msys64/mingw64/bin/g++.exe'
& $compiler -std=c++17 -O2 -shared -static -static-libgcc -static-libstdc++ '-Wl,--kill-at' `
    (Join-Path $PSScriptRoot 'viewer-taskbar-group.cpp') `
    -o (Join-Path $PSScriptRoot 'viewer-taskbar-group-v2.dll') `
    -lole32 -lshell32 -lshlwapi -lpropsys -loleacc -loleaut32 -lgdi32 -luuid
if ($LASTEXITCODE -ne 0) { throw 'Taskbar group helper build failed' }
