param([switch]$Interactive)
$ErrorActionPreference='Stop'
Import-Module (Join-Path $PSHOME 'Modules/Microsoft.PowerShell.Utility/Microsoft.PowerShell.Utility.psd1') -ErrorAction Stop
$directory=[IO.Path]::GetFullPath($PSScriptRoot)
& (Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/powershell.exe') -NoProfile -NonInteractive -ExecutionPolicy Bypass -File (Join-Path $directory 'install-shell.ps1') -MediaOpenPolicyOnly
if($LASTEXITCODE -ne 0){throw 'Media open policy repair failed'}
$policy=Get-Content -LiteralPath (Join-Path $directory 'shell-policy.json') -Raw | ConvertFrom-Json
$identity=[Security.Principal.WindowsIdentity]::GetCurrent()
$admin=([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if(!$admin){
    if(!$Interactive){throw 'Administrator rights are required for the Shell thumbnail COM registration'}
    $args='-NoLogo -NoProfile -ExecutionPolicy Bypass -File "'+$PSCommandPath+'" -Interactive'
    $child=Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -Verb RunAs -ArgumentList $args -WindowStyle Hidden -Wait -PassThru
    exit $child.ExitCode
}
& (Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/powershell.exe') -NoProfile -NonInteractive -ExecutionPolicy Bypass -File (Join-Path $directory 'ensure-media-tools.ps1')
if($LASTEXITCODE -ne 0){throw 'Media dependency installation failed'}
$folder=[IO.Path]::GetFullPath((Join-Path $directory '../cache/associations'))
[IO.Directory]::CreateDirectory($folder) | Out-Null
# PowerShell Add-Type and child compiler scratch files are project-local too.
$runtime=[IO.Path]::GetFullPath((Join-Path $directory '../cache/runtime'));[IO.Directory]::CreateDirectory($runtime) | Out-Null
$env:TEMP=$runtime;$env:TMP=$runtime
$guard=Join-Path $directory 'media-association-guard.exe'
$restartGuard=$false
try{
    $run=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\Microsoft\Windows\CurrentVersion\Run',$false)
    if($run){try{$restartGuard=[string]$run.GetValue('UMV Associations') -eq ('"'+$guard+'" --watch')}finally{$run.Dispose()}}
    $stop=Start-Process -FilePath $guard -ArgumentList '--stop' -WindowStyle Hidden -Wait -PassThru
    $processes=@(Get-Process -Name media-association-guard -ErrorAction SilentlyContinue | Where-Object {$_.Path -eq $guard})
    if($processes.Count){$processes | Wait-Process -Timeout 10}
    $registrations=@(
        @{Id=$policy.iconHandler;Dll=$policy.iconProviderPath},
        @{Id=$policy.thumbnailHandler;Dll=$policy.thumbnailProviderPath},
        @{Id='{c5aec3ec-e812-4677-a9a7-4fee1f9aa000}';Dll='Icaros-3.3.6/64-bit/IcarosThumbnailProvider.dll'}
    )
    foreach($item in $registrations){
        $dll=Join-Path $directory $item.Dll;if(!(Test-Path -LiteralPath $dll)){throw "Missing Shell provider: $dll"}
        foreach($hive in @([Microsoft.Win32.Registry]::CurrentUser,[Microsoft.Win32.Registry]::LocalMachine)){
            $key=$hive.CreateSubKey('Software\Classes\CLSID\'+$item.Id+'\InprocServer32')
            try{$key.SetValue('',$dll);$key.SetValue('ThreadingModel','Apartment')}finally{$key.Dispose()}
        }
    }
    foreach($hive in @([Microsoft.Win32.Registry]::CurrentUser,[Microsoft.Win32.Registry]::LocalMachine)){
        $key=$hive.CreateSubKey('Software\Classes\CLSID\'+$policy.thumbnailHandler)
        try{$key.SetValue('DisableProcessIsolation',1,[Microsoft.Win32.RegistryValueKind]::DWord)}finally{$key.Dispose()}
    }
    $key=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Software\mpv-viewer')
    try{foreach($tool in @('ffmpeg','ffprobe')){$exe=Join-Path $directory ('ffmpeg/bin/'+$tool+'.exe');if(!(Test-Path -LiteralPath $exe)){throw "Missing bundled tool: $exe"};$key.SetValue($tool,$exe)}}finally{$key.Dispose()}
    # Explicit repair is a deliberate new attempt after a backend update/failure.
    $blocked=Join-Path $folder 'association-repair-state.json'
    if(Test-Path -LiteralPath $blocked){[IO.File]::Delete($blocked)}
    $once=Start-Process -FilePath $guard -ArgumentList '--once' -WindowStyle Hidden -Wait -PassThru
    if($once.ExitCode){throw 'Association repair failed; see cache/associations/association-status.json'}
    Import-Module (Join-Path $directory 'shell-maintenance.psm1') -Force
    $cleanup=Remove-ObsoleteShellRegistration $directory $policy
    $report=[ordered]@{ok=$true;mode='manual';removed=$cleanup.removed;skipped=$cleanup.skipped}
    $report | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $folder 'repair-report.json') -Encoding UTF8
    Write-Output ('Repaired all supported formats. Removed obsolete entries: '+$cleanup.removed.Count+'.')
    if($Interactive){Add-Type -AssemblyName System.Windows.Forms;[Windows.Forms.MessageBox]::Show('File associations and icons repaired.','通用媒体视听器') | Out-Null}
}catch{
    [pscustomobject]@{ok=$false;error=$_.Exception.Message} | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $folder 'repair-report.json') -Encoding UTF8
    if($Interactive){Add-Type -AssemblyName System.Windows.Forms;[Windows.Forms.MessageBox]::Show($_.Exception.Message,'通用媒体视听器修复失败') | Out-Null}
    Write-Error $_;exit 1
}finally{
    if($restartGuard){Start-Process -FilePath $guard -ArgumentList '--watch' -WindowStyle Hidden | Out-Null}
}
