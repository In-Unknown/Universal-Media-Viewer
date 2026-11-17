# One-time migration of known generated files only. No arbitrary profile cleanup.
$ErrorActionPreference='Stop'
$cache=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../cache'))
$old=[IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA 'mpv-viewer'))
$oldCovers=Join-Path $old 'covers-v2'
$newCovers=Join-Path $cache 'covers-v2'
$state=Join-Path $cache 'associations'
[IO.Directory]::CreateDirectory($newCovers) | Out-Null
[IO.Directory]::CreateDirectory($state) | Out-Null
$report=[ordered]@{moved_covers=0;removed_temp=0;removed_temp_bytes=0;remaining=@();active_players=@()}
function Assert-DirectChild([string]$path,[string]$parent){
    $resolved=[IO.Path]::GetFullPath($path)
    if([IO.Path]::GetDirectoryName($resolved) -ne [IO.Path]::GetFullPath($parent)){throw "Cleanup path escapes expected directory: $resolved"}
    if((Get-Item -LiteralPath $resolved -Force).Attributes -band [IO.FileAttributes]::ReparsePoint){throw "Refusing reparse-point cleanup: $resolved"}
}
if(Test-Path -LiteralPath $old){
    if((Get-Item -LiteralPath $old -Force).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Retired runtime directory is a reparse point'}
    if(Test-Path -LiteralPath $oldCovers){
        Assert-DirectChild $oldCovers $old
        foreach($file in Get-ChildItem -LiteralPath $oldCovers -File -Force){
            Assert-DirectChild $file.FullName $oldCovers
            if($file.Name -match '^[a-f0-9]{64}\.(png|ico|shell\.ico|info|kind|fail)$'){
                $target=Join-Path $newCovers $file.Name
                if(Test-Path -LiteralPath $target){
                    Assert-DirectChild $target $newCovers
                    if((Get-FileHash -LiteralPath $file.FullName).Hash -ne (Get-FileHash -LiteralPath $target).Hash){$report.remaining+=$file.FullName;continue}
                    Remove-Item -LiteralPath $file.FullName -Force
                }else{Move-Item -LiteralPath $file.FullName -Destination $target}
                $report.moved_covers++
            }elseif($file.Name -match '^[a-f0-9]{64}\.(streams|duration)$' -or $file.Name -in @('trim.marker','worker.launch','icon-diagnostic.txt')){Remove-Item -LiteralPath $file.FullName -Force}
            else{$report.remaining+=$file.FullName}
        }
        if(!(Get-ChildItem -LiteralPath $oldCovers -Force | Select-Object -First 1)){[IO.Directory]::Delete($oldCovers)}
    }
    foreach($name in @('association-status.json','association-backend-status.json','association-repair-state.json')){
        $file=Join-Path $old $name;if(!(Test-Path -LiteralPath $file)){continue}
        Assert-DirectChild $file $old
        # The newly generated in-project status supersedes a stopped watcher's status.
        if(Test-Path -LiteralPath (Join-Path $state $name)){Remove-Item -LiteralPath $file -Force}
        else{Move-Item -LiteralPath $file -Destination (Join-Path $state $name)}
    }
    if(!(Get-ChildItem -LiteralPath $old -Force | Select-Object -First 1)){[IO.Directory]::Delete($old)}
    else{$report.remaining+=@(Get-ChildItem -LiteralPath $old -Force | ForEach-Object FullName)}
}
$temp=[IO.Path]::GetFullPath([Environment]::GetEnvironmentVariable('TEMP','Process'))
foreach($file in Get-ChildItem -LiteralPath $temp -File -Force){
    if($file.Name -notmatch '^mpv-(?:audio-theme|audio|spectrum|media-source|open|capture|svg)-(\d+)(?:[-.].*)?\.(?:png|bmp|json)$'){continue}
    $owner=[int]$Matches[1];$process=Get-Process -Id $owner -ErrorAction SilentlyContinue
    if($process -and $process.ProcessName -eq 'mpv'){$report.active_players+=$owner;$report.remaining+=$file.FullName;continue}
    Assert-DirectChild $file.FullName $temp
    $report.removed_temp_bytes+=$file.Length
    Remove-Item -LiteralPath $file.FullName -Force;$report.removed_temp++
}
$report.active_players=@($report.active_players | Select-Object -Unique)
$report | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $state 'migration-report.json') -Encoding UTF8
$report | ConvertTo-Json -Depth 4 -Compress
