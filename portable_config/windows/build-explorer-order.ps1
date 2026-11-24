$ErrorActionPreference='Stop'
Push-Location $PSScriptRoot
try {
    & g++ -std=c++17 -O2 -s -municode -static -Wall -Wextra -o explorer-order.exe explorer-order.cpp third-party/cjson/cJSON.cpp -lole32 -loleaut32 -luuid -lshell32 -lshlwapi
    if($LASTEXITCODE -ne 0){throw 'Explorer order helper compilation failed'}
} finally {Pop-Location}
