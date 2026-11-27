$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..')).TrimEnd('\') + '\'
$stopped = 0
foreach ($process in @(Get-Process -ErrorAction SilentlyContinue)) {
    try {
        if ($process.Id -eq $PID -or $process.ProcessName -like 'unins*.exe') { continue }
        $path = $process.Path
        if (!$path -or !$path.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) { continue }
        Stop-Process -Id $process.Id -Force -ErrorAction Stop
        $stopped++
    } catch [System.ComponentModel.Win32Exception] {
        # Protected system processes do not expose their executable path.
    } catch [System.InvalidOperationException] {
        # The process exited before it could be stopped.
    }
}
Write-Output "Stopped $stopped UMV processes before uninstall."
