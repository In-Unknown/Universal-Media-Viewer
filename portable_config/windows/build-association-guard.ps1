$ErrorActionPreference='Stop'
Push-Location $PSScriptRoot
try {
    $output=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../cache/runtime/media-association-guard-build.exe'))
    [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($output)) | Out-Null
    & g++ -std=c++17 -O2 -municode -mwindows -static -Wall -Wextra -o $output media-association-guard.cpp third-party/cjson/cJSON.cpp -ladvapi32 -lshell32 -lshlwapi
    if($LASTEXITCODE -ne 0){throw 'Media association guard compilation failed'}
    $target=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot 'media-association-guard.exe'))
    $running=@(Get-CimInstance Win32_Process -Filter "Name = 'media-association-guard.exe'" |
        Where-Object {[string]::Equals($_.ExecutablePath,$target,[StringComparison]::OrdinalIgnoreCase)})
    if($running.Count){
        & $target --stop
        foreach($process in $running){
            for($attempt=0;$attempt -lt 50;$attempt++){
                if(!(Get-Process -Id $process.ProcessId -ErrorAction SilentlyContinue)){break}
                Start-Sleep -Milliseconds 100
            }
            if(Get-Process -Id $process.ProcessId -ErrorAction SilentlyContinue){throw 'Association guard did not stop for replacement'}
        }
    }
    Copy-Item -LiteralPath $output -Destination $target -Force
    if($running.Count){Start-Process -FilePath $target -ArgumentList '--watch' -WindowStyle Hidden | Out-Null}
} finally {
    if($output -and (Test-Path -LiteralPath $output)){Remove-Item -LiteralPath $output -Force}
    Pop-Location
}
