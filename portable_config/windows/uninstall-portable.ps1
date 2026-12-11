# Run from the installed tree; the independent updater owns final directory removal.
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
if (!(Test-Path -LiteralPath (Join-Path $root 'RELEASE-MANIFEST.json')) -or
    !(Test-Path -LiteralPath (Join-Path $root 'umv.exe'))) { throw 'Not a managed UMV installation' }
$shell = Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/powershell.exe'
function Invoke-UninstallStep([string]$name, [string[]]$arguments = @()) {
    & $shell -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot $name) @arguments
    if ($LASTEXITCODE -ne 0) { throw "Uninstall step failed: $name ($LASTEXITCODE)" }
}
Invoke-UninstallStep 'install-association-guard.ps1' @('-Disable')
Invoke-UninstallStep 'uninstall-runtime.ps1'
Invoke-UninstallStep 'install-media-source.ps1' @('-Restore')
Invoke-UninstallStep 'install-shell.ps1' @('-Restore')
$hash = (Get-FileHash -LiteralPath (Join-Path $root 'RELEASE-MANIFEST.json') -Algorithm SHA256).Hash
Invoke-UninstallStep 'uninstall-explorer.ps1' @('-ManifestHash', $hash)
