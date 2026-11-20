$ErrorActionPreference='Stop'
Push-Location $PSScriptRoot
try {
    $libs=@('-lole32','-luuid','-lshlwapi','-lshell32','-ladvapi32','-lwindowscodecs','-lbcrypt','-lgdi32')
    & g++ -std=c++17 -shared -O2 -static -o media-shell-v11.dll media-icon.cpp @libs
    if($LASTEXITCODE){throw 'Shell provider build failed'}
    & g++ -std=c++17 -municode -O2 -static -o cover-worker.exe cover-worker.cpp @libs
    if($LASTEXITCODE){throw 'Cover worker build failed'}
}finally{Pop-Location}
