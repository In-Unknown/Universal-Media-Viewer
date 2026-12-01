$ErrorActionPreference='Stop'
# Called after restoring this installation's Shell registration. Restrict the
# shutdown to the session containing the uninstaller, not other signed-in users.
$session=[Diagnostics.Process]::GetCurrentProcess().SessionId
$uninstaller=(Get-CimInstance Win32_Process -Filter "ProcessId=$PID").ParentProcessId
$powershell=Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/powershell.exe'
$explorer=Join-Path $env:SystemRoot 'explorer.exe'
# This helper has no files in the installation directory. It waits until the
# uninstaller has finished deleting its own data, then restores the shell.
$command='$deadline=(Get-Date).AddMinutes(2);while((Get-Date) -lt $deadline -and (Get-Process -Id '+$uninstaller+' -ErrorAction SilentlyContinue)){Start-Sleep -Milliseconds 250};Start-Process -FilePath "'+$explorer+'" -WindowStyle Hidden'
$encoded=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
Start-Process -FilePath $powershell -ArgumentList @('-NoProfile','-NonInteractive','-EncodedCommand',$encoded) -WindowStyle Hidden | Out-Null
foreach($process in @(Get-Process explorer -ErrorAction SilentlyContinue)){
    if($process.SessionId -ne $session){continue}
    try {
        Stop-Process -Id $process.Id -Force -ErrorAction Stop
        Wait-Process -Id $process.Id -Timeout 10 -ErrorAction SilentlyContinue
        if(Get-Process -Id $process.Id -ErrorAction SilentlyContinue){throw 'Explorer did not exit before uninstall'}
    }
    catch [System.InvalidOperationException] {continue}
}
