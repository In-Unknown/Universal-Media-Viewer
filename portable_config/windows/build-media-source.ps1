$ErrorActionPreference='Stop'
Push-Location $PSScriptRoot
try {
    & g++ -std=c++17 -O2 -municode -static -Wall -Wextra -Wno-unused-parameter -o media-source-next.exe media-source.cpp ncmdump/aes.cpp third-party/cjson/cJSON.cpp -lws2_32 -lbcrypt -lz
    if($LASTEXITCODE -ne 0){throw 'Media source compilation failed'}
    # Windows permits renaming a running image but not overwriting it. Existing
    # players keep their image mapped; new players open the new executable.
    $old=Join-Path $PSScriptRoot ('media-source-retired-'+[guid]::NewGuid().ToString('N')+'.exe')
    if(Test-Path -LiteralPath (Join-Path $PSScriptRoot 'media-source.exe')){
        Move-Item -LiteralPath (Join-Path $PSScriptRoot 'media-source.exe') -Destination $old
    }
    try {Move-Item -LiteralPath (Join-Path $PSScriptRoot 'media-source-next.exe') -Destination (Join-Path $PSScriptRoot 'media-source.exe')}
    catch {if(Test-Path -LiteralPath $old){Move-Item -LiteralPath $old -Destination (Join-Path $PSScriptRoot 'media-source.exe')};throw}
    Get-ChildItem -LiteralPath $PSScriptRoot -Filter 'media-source-retired-*.exe' | ForEach-Object {
        $retiredImage=$_
        try {Remove-Item -LiteralPath $retiredImage.FullName -ErrorAction Stop} catch {Write-Host ('In-use previous helper retained: '+$retiredImage.Name)}
    }
} finally { Pop-Location }
