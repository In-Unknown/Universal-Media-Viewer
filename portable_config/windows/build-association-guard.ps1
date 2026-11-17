$ErrorActionPreference='Stop'
Push-Location $PSScriptRoot
try {
    & g++ -std=c++17 -O2 -municode -mwindows -static -Wall -Wextra -o media-association-guard.exe media-association-guard.cpp third-party/cjson/cJSON.cpp -ladvapi32 -lshell32 -lshlwapi
    if($LASTEXITCODE -ne 0){throw 'Media association guard compilation failed'}
} finally {Pop-Location}
