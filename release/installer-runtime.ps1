param(
    [Parameter(Mandatory=$true)][string]$Archive,
    [Parameter(Mandatory=$true)][string]$Destination,
    [Parameter(Mandatory=$true)][string]$Version
)
$ErrorActionPreference='Stop'
if(!(Test-Path -LiteralPath $Archive -PathType Leaf)){throw 'Verified runtime archive is missing'}
if(Test-Path -LiteralPath $Destination){throw 'Runtime extraction destination must be empty'}
[IO.Directory]::CreateDirectory($Destination) | Out-Null
Expand-Archive -LiteralPath $Archive -DestinationPath $Destination
$root=Join-Path $Destination ('umv-'+$Version)
if(!(Test-Path -LiteralPath (Join-Path $root 'umv.exe') -PathType Leaf) -or
   !(Test-Path -LiteralPath (Join-Path $root 'portable_config/windows/install-shell.ps1') -PathType Leaf)){
    throw 'Runtime archive has no expected UMV entry points'
}
