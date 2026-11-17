param([switch]$Disable)
$ErrorActionPreference='Stop'
$guard=Join-Path $PSScriptRoot 'media-association-guard.exe'
$run=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Software\Microsoft\Windows\CurrentVersion\Run')
try {
    if($Disable){
        $run.DeleteValue('mpv Viewer Associations',$false)
        if(Test-Path -LiteralPath $guard){Start-Process -FilePath $guard -ArgumentList '--stop' -WindowStyle Hidden -Wait}
        Write-Output 'Association maintenance disabled. Existing file associations remain unchanged.'
    }else{
        if(!(Test-Path -LiteralPath $guard)){throw 'Build the association guard first'}
        $run.SetValue('mpv Viewer Associations',('"'+$guard+'" --watch'),[Microsoft.Win32.RegistryValueKind]::String)
        $process=Start-Process -FilePath $guard -ArgumentList '--once' -WindowStyle Hidden -Wait -PassThru
        Start-Process -FilePath $guard -ArgumentList '--watch' -WindowStyle Hidden
        $statusPath=Join-Path $PSScriptRoot '../cache/associations/association-status.json'
        if(Test-Path -LiteralPath $statusPath){Get-Content -LiteralPath $statusPath -Raw}
        if($process.ExitCode -ne 0){Write-Warning 'Some associations could not be repaired; see association-status.json for exact registry errors.'}
    }
}finally{$run.Dispose()}
