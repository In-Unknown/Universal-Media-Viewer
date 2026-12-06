param([switch]$Disable,[switch]$DisableAllUsers,[switch]$Bootstrap)
$ErrorActionPreference='Stop'
$guard=Join-Path $PSScriptRoot 'media-association-guard.exe'
function Set-BootstrapReady {
    $state=[IO.Directory]::CreateDirectory((Join-Path $PSScriptRoot '../cache/associations'))
    $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    [IO.File]::WriteAllText((Join-Path $state.FullName ('bootstrap-v1-'+$sid)),'')
}
if($DisableAllUsers){
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
    if(!([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){
        throw 'Administrator rights are required to remove installed association maintenance'
    }
    $command='"'+$guard+'" --watch'
    foreach($sid in [Microsoft.Win32.Registry]::Users.GetSubKeyNames()){
        if($sid -notmatch '^S-1-5-21-\d+-\d+-\d+-\d+$'){continue}
        $run=[Microsoft.Win32.Registry]::Users.OpenSubKey($sid+'\Software\Microsoft\Windows\CurrentVersion\Run',$true)
        if($run){try{foreach($name in @('UMV Associations','mpv Viewer Associations')){if([string]$run.GetValue($name) -eq $command){$run.DeleteValue($name,$false)}}}finally{$run.Dispose()}}
    }
    Get-Process -Name media-association-guard -ErrorAction SilentlyContinue |
        Where-Object {$_.Path -eq $guard} | Stop-Process -Force
    exit 0
}
$run=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Software\Microsoft\Windows\CurrentVersion\Run')
try {
    $command='"'+$guard+'" --watch'
    if([string]$run.GetValue('mpv Viewer Associations') -eq $command){
        $run.DeleteValue('mpv Viewer Associations',$false)
    }
    if($Bootstrap){
        $player=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..\umv.exe'))
        if(!(Test-Path -LiteralPath $player)){exit 0}
        if(!(Test-Path -LiteralPath $guard)){throw 'Association maintenance executable is missing'}
        if([string]$run.GetValue('UMV Associations') -ne $command){
            Start-Process -FilePath $guard -ArgumentList '--stop' -WindowStyle Hidden -Wait | Out-Null
            & (Join-Path $PSScriptRoot 'repair-taskbar-shortcuts.ps1')
        }
        $run.SetValue('UMV Associations',$command,[Microsoft.Win32.RegistryValueKind]::String)
        Start-Process -FilePath $guard -ArgumentList '--watch' -WindowStyle Hidden | Out-Null
        & (Join-Path $PSScriptRoot 'portable-cleanup.ps1')
        & (Join-Path $PSScriptRoot 'explorer-alert-policy.ps1') -Mode Bootstrap
        Set-BootstrapReady
        exit 0
    }
    if($Disable){
        if([string]$run.GetValue('UMV Associations') -eq $command){
            $run.DeleteValue('UMV Associations',$false)
        }
        if(Test-Path -LiteralPath $guard){Start-Process -FilePath $guard -ArgumentList '--stop' -WindowStyle Hidden -Wait}
        Write-Output 'Association maintenance disabled. Existing file associations remain unchanged.'
    }else{
        if(!(Test-Path -LiteralPath $guard)){throw 'Build the association guard first'}
        if([string]$run.GetValue('UMV Associations') -ne $command){
            Start-Process -FilePath $guard -ArgumentList '--stop' -WindowStyle Hidden -Wait | Out-Null
        }
        $process=Start-Process -FilePath $guard -ArgumentList '--once' -WindowStyle Hidden -Wait -PassThru
        Start-Process -FilePath $guard -ArgumentList '--watch' -WindowStyle Hidden | Out-Null
        $run.SetValue('UMV Associations',$command,[Microsoft.Win32.RegistryValueKind]::String)
        $statusPath=Join-Path $PSScriptRoot '../cache/associations/association-status.json'
        & (Join-Path $PSScriptRoot 'portable-cleanup.ps1')
        if(Test-Path -LiteralPath $statusPath){Get-Content -LiteralPath $statusPath -Raw}
        Set-BootstrapReady
        if($process.ExitCode -ne 0){Write-Warning 'Some associations could not be repaired; see association-status.json for exact registry errors.';exit 1}
    }
}finally{$run.Dispose()}
