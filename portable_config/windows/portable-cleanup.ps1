# The cleanup task runs as the signed-in user. Keep its recovery data outside
# the portable tree so deleting that tree while signed out is recoverable.
param([ValidateSet('Register','Collect')] [string]$Mode='Register')
$ErrorActionPreference='Stop'
$sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$taskName='UMV portable cleanup '+$sid
$store=Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'UMV\PortableCleanup'
$taskScript=Join-Path $store 'portable-cleanup.ps1'
$launcher=Join-Path $store 'portable-cleanup.js'

function Missing-Player($root) {
    if (![IO.Directory]::Exists([IO.Path]::GetPathRoot($root))) {return $false}
    try {[void][IO.File]::GetAttributes((Join-Path $root 'umv.exe'));return $false}
    catch [IO.FileNotFoundException] {return $true}
    catch [IO.DirectoryNotFoundException] {return $true}
    catch {return $false}
}

function Remove-PackageFiles($root,$manifestPath) {
    $pending=$false
    $locked=@{}
    if (![IO.Directory]::Exists($root)) {return $true}
    $manifest=Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $folders=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $files=@($manifest.files.PSObject.Properties | ForEach-Object {
        [pscustomobject]@{Name=$_.Name;Hash=$_.Value.sha256}
    })
    $files+= [pscustomobject]@{Name='RELEASE-MANIFEST.json';Hash=(Get-FileHash -LiteralPath $manifestPath).Hash}
    foreach($entry in $files){
        if($entry.Name -match '[:*?]' -or [IO.Path]::IsPathRooted($entry.Name) -or
           ($entry.Name -split '[/\\]') -contains '..'){throw 'Invalid package manifest path'}
        $path=[IO.Path]::GetFullPath((Join-Path $root $entry.Name))
        if(!$path.StartsWith($root+'\',[StringComparison]::OrdinalIgnoreCase)){throw 'Path outside portable installation'}
        # Check ancestors first. A moved installation or a link is not ours to delete.
        $linked=$false
        for($dir=$path;$dir;$dir=[IO.Path]::GetDirectoryName($dir)){
            if(([IO.File]::Exists($dir) -or [IO.Directory]::Exists($dir)) -and
               ([IO.File]::GetAttributes($dir) -band [IO.FileAttributes]::ReparsePoint)){$linked=$true;break}
        }
        if($linked){continue}
        $dir=[IO.Path]::GetDirectoryName($path)
        while($dir -and $folders.Add($dir) -and $dir -ne $root){$dir=[IO.Path]::GetDirectoryName($dir)}
        if(![IO.File]::Exists($path)){continue}
        if(!(Missing-Player $root)){return $false}
        try{
            if((Get-FileHash -LiteralPath $path).Hash -eq $entry.Hash){[IO.File]::Delete($path)}
        }catch [IO.IOException] {
            if(($_.Exception.GetBaseException().HResult -band 65535) -in 32,33){$locked[$entry.Name]=$entry.Hash}else{$pending=$true}
        }catch [UnauthorizedAccessException] {$pending=$true}
    }
    if($locked.Count -and (Missing-Player $root)){
        $release=Join-Path ([IO.Path]::GetDirectoryName($manifestPath)) 'uninstall-explorer.ps1'
        & $release -PortableRoot $root -LockedFiles $locked | Out-Null
        foreach($name in $locked.Keys){if([IO.File]::Exists((Join-Path $root $name))){$pending=$true}}
    }
    foreach($dir in ($folders | Sort-Object Length -Descending)){
        try{[IO.Directory]::Delete($dir,$false)}catch [IO.IOException] {} catch [UnauthorizedAccessException] {}
    }
    return !$pending
}

$mutex=[Threading.Mutex]::new($false,'Local\UMV-PortableCleanup-'+$sid)
$held=$false
try{
    try{$held=$mutex.WaitOne(30000)}catch [Threading.AbandonedMutexException] {$held=$true}
    if(!$held){throw 'Portable cleanup is busy'}
    if($Mode -eq 'Register'){
        $root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..')).TrimEnd('\')
        $manifest=Join-Path $root 'RELEASE-MANIFEST.json'
        if(!(Test-Path -LiteralPath $manifest -PathType Leaf) -or
           !(Test-Path -LiteralPath (Join-Path $root 'umv.exe') -PathType Leaf) -or
           (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'installation-mode.flag'))){return}
        $digest=[Security.Cryptography.SHA256]::Create()
        try{$id=[BitConverter]::ToString($digest.ComputeHash([Text.Encoding]::Unicode.GetBytes($root.ToUpperInvariant()))).Replace('-','')}finally{$digest.Dispose()}
        $record=Join-Path $store $id
        $owner=Join-Path $record 'owner.txt'
        $saved=Join-Path $record 'RELEASE-MANIFEST.json'
        $service=New-Object -ComObject Schedule.Service
        $service.Connect()
        $folder=$service.GetFolder('\')
        $hostPath=Join-Path ([Environment]::SystemDirectory) 'wscript.exe'
        $arguments='//B //NoLogo //E:JScript "'+$launcher+'"'
        $registered=$null
        try {$registered=$folder.GetTask($taskName)} catch {
            if ($_.Exception.GetBaseException().HResult -ne -2147024894) {throw}
        }
        $actionCurrent=$false
        if ($registered) {
            $actions=$registered.Definition.Actions
            $actionCurrent=$actions.Count -eq 1 -and $actions.Item(1).Path -eq $hostPath -and $actions.Item(1).Arguments -ceq $arguments
        }
        $launcherSource=Join-Path $PSScriptRoot 'portable-cleanup.js'
        if($actionCurrent -and [IO.File]::Exists($owner) -and [IO.File]::Exists($taskScript) -and [IO.File]::Exists($launcher) -and
           (Get-FileHash -LiteralPath $launcher).Hash -eq (Get-FileHash -LiteralPath $launcherSource).Hash -and
           [IO.File]::GetLastWriteTimeUtc($saved) -eq [IO.File]::GetLastWriteTimeUtc($manifest) -and
           (Get-FileHash -LiteralPath $taskScript).Hash -eq (Get-FileHash -LiteralPath $PSCommandPath).Hash){return}
        [void][IO.Directory]::CreateDirectory($record)
        Copy-Item -LiteralPath $launcherSource -Destination $launcher -Force
        Copy-Item -LiteralPath $PSCommandPath -Destination $taskScript -Force
        Copy-Item -LiteralPath $manifest -Destination $saved -Force
        foreach($name in 'media-association-guard.exe','media-formats.json','shell-policy.json','uninstall-explorer.ps1'){
            Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination (Join-Path $record $name) -Force
        }
        $task=$service.NewTask(0)
        $task.RegistrationInfo.Description='Clean up deleted UMV portable copies for this user.'
        $task.Principal.UserId=$sid
        $task.Principal.LogonType=3
        $task.Principal.RunLevel=0
        $task.Settings.DisallowStartIfOnBatteries=$false
        $task.Settings.StopIfGoingOnBatteries=$false
        $task.Settings.StartWhenAvailable=$true
        $logon=$task.Triggers.Create(9)
        $logon.UserId=$sid
        $daily=$task.Triggers.Create(2)
        $daily.StartBoundary=[DateTime]::Now.AddMinutes(5).ToString('yyyy-MM-ddTHH:mm:ss')
        $daily.DaysInterval=1
        $daily.Repetition.Interval='PT15M'
        $daily.Repetition.Duration='P1D'
        $action=$task.Actions.Create(0)
        $action.Path=$hostPath
        $action.WorkingDirectory=[Environment]::SystemDirectory
        $action.Arguments=$arguments
        [void]$folder.RegisterTaskDefinition($taskName,$task,6,$sid,$null,3,$null)
        [IO.File]::WriteAllText($owner,$root)
        return
    }
    foreach($record in [IO.Directory]::GetDirectories($store)){
        $owner=Join-Path $record 'owner.txt'
        if(![IO.File]::Exists($owner)){continue}
        $root=[IO.File]::ReadAllText($owner)
        if($root -ne [IO.Path]::GetFullPath($root) -or $root -eq [IO.Path]::GetPathRoot($root)){continue}
        if(!(Missing-Player $root)){continue}
        Start-Sleep -Seconds 5
        if(!(Missing-Player $root)){continue}
        $machine=[Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine','Registry64')
        $state=$machine.OpenSubKey('SOFTWARE\Universal Media Viewer\ExplorerAlert')
        try {
            if($state){
                $witness=[string]$state.GetValue(('Witness:'+(Join-Path $root 'umv.exe')))
                if($witness -match ('^'+[regex]::Escape($sid)+'\|([a-f0-9]{32})$')){
                    $token=$matches[1]
                    $ticket=Join-Path $record 'ticket.txt'
                    [IO.File]::WriteAllText($ticket,$token)
                    $report=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Software\UMV\RemovedPortableCopies')
                    try{$report.SetValue($token,1,'DWord')}finally{$report.Dispose()}
                    & (Join-Path ([Environment]::SystemDirectory) 'schtasks.exe') /Run /TN 'UMV Explorer association notifications' | Out-Null
                    for($i=0;$i -lt 12 -and $state.GetValue(('Witness:'+(Join-Path $root 'umv.exe')));$i++){Start-Sleep -Milliseconds 250}
                    if($state.GetValue(('Witness:'+(Join-Path $root 'umv.exe')))){continue}
                }
            }
        }finally{if($state){$state.Dispose()};$machine.Dispose()}
        $guard=Join-Path $record 'media-association-guard.exe'
        $child=Start-Process -FilePath $guard -ArgumentList ('--cleanup-removed "'+$root+'"') -WindowStyle Hidden -PassThru -Wait
        if($child.ExitCode -ne 0){continue}
        if(!(Remove-PackageFiles $root (Join-Path $record 'RELEASE-MANIFEST.json'))){continue}
        $ticket=Join-Path $record 'ticket.txt'
        if([IO.File]::Exists($ticket)){
            $report=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\UMV\RemovedPortableCopies',$true)
            if($report){try{$report.DeleteValue([IO.File]::ReadAllText($ticket),$false)}finally{$report.Dispose()}}
        }
        foreach($name in 'media-association-guard.exe','media-formats.json','shell-policy.json','uninstall-explorer.ps1','RELEASE-MANIFEST.json','owner.txt','ticket.txt'){
            [IO.File]::Delete((Join-Path $record $name))
        }
        [IO.Directory]::Delete($record,$false)
    }
    if(![IO.Directory]::GetDirectories($store).Length){
        $service=New-Object -ComObject Schedule.Service
        $service.Connect()
        $service.GetFolder('\').DeleteTask($taskName,0)
        [IO.File]::Delete($launcher)
        [IO.File]::Delete($taskScript)
        [IO.Directory]::Delete($store,$false)
    }
}finally{if($held){$mutex.ReleaseMutex()};$mutex.Dispose()}
