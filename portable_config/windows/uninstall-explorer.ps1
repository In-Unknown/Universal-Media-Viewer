$ErrorActionPreference='Stop'
# Called after restoring this installation's Shell registration. Restrict the
# shutdown to the session containing the uninstaller, not other signed-in users.
$session=[Diagnostics.Process]::GetCurrentProcess().SessionId
foreach($process in @(Get-Process explorer -ErrorAction SilentlyContinue)){
    if($process.SessionId -ne $session){continue}
    try {
        Stop-Process -Id $process.Id -Force -ErrorAction Stop
        Wait-Process -Id $process.Id -Timeout 10 -ErrorAction SilentlyContinue
        if(Get-Process -Id $process.Id -ErrorAction SilentlyContinue){throw 'Explorer did not exit before uninstall'}
    }
    catch [System.InvalidOperationException] {continue}
}
