param(
    [Parameter(Mandatory=$true)][string]$Script,
    [Parameter(Mandatory=$true)][string]$LogDir
)
$ErrorActionPreference='Stop'
[IO.Directory]::CreateDirectory($LogDir) | Out-Null
$stdout=Join-Path $LogDir 'registration-output.log'
$stderr=Join-Path $LogDir 'registration-error.log'
$shell=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
try {
    $process=Start-Process -FilePath $shell -ArgumentList @('-NoProfile','-NonInteractive',
        '-ExecutionPolicy','Bypass','-File',('"'+$Script+'"')) -Wait -PassThru -WindowStyle Hidden `
        -RedirectStandardOutput $stdout -RedirectStandardError $stderr
    if($process.ExitCode -ne 0){exit $process.ExitCode}
    exit 0
} catch {
    $_ | Format-List * -Force | Out-String | Add-Content -LiteralPath $stderr -Encoding UTF8
    exit 1
}
