# Download a pinned candidate for review. Never executes it or changes the active backend.
param(
    [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$')][string]$Repository,
    [Parameter(Mandatory)][ValidatePattern('^[a-fA-F0-9]{40}$')][string]$Commit,
    [Parameter(Mandatory)][ValidatePattern('^[a-fA-F0-9]{64}$')][string]$Sha256
)
$ErrorActionPreference='Stop'
Import-Module (Join-Path $PSHOME 'Modules/Microsoft.PowerShell.Utility/Microsoft.PowerShell.Utility.psd1') -ErrorAction Stop
$candidate=Join-Path $PSScriptRoot ('association-backend-candidates/'+$Repository.Replace('/','-')+'-'+$Commit)
if(Test-Path -LiteralPath $candidate){throw "Candidate already exists: $candidate"}
$url="https://raw.githubusercontent.com/$Repository/$Commit"
# Keep downloads in memory until source integrity and syntax have been checked.
$client=New-Object Net.WebClient
try{$source=$client.DownloadData("$url/SFTA.ps1");$readme=$client.DownloadData("$url/README.md")}finally{$client.Dispose()}
$hasher=[Security.Cryptography.SHA256]::Create()
try{$actual=[BitConverter]::ToString($hasher.ComputeHash($source)).Replace('-','')}finally{$hasher.Dispose()}
if($actual -ne $Sha256){throw "Candidate SHA-256 differs: $actual"}
$text=[Text.Encoding]::UTF8.GetString($source)
$tokens=$null;$parseErrors=$null
$ast=[Management.Automation.Language.Parser]::ParseInput($text,[ref]$tokens,[ref]$parseErrors)
if($parseErrors.Count){throw ($parseErrors | Out-String)}
$entry=$ast.Find({param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Set-FTA'},$true)
if(!$entry){throw 'Candidate does not expose Set-FTA'}
[IO.Directory]::CreateDirectory($candidate) | Out-Null
[IO.File]::WriteAllBytes((Join-Path $candidate 'SFTA.ps1'),$source)
[IO.File]::WriteAllBytes((Join-Path $candidate 'README.md'),$readme)
[pscustomobject]@{repository="https://github.com/$Repository";commit=$Commit;sha256=$actual;reviewed=$false} | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $candidate 'UPSTREAM.json') -Encoding UTF8
Write-Output "Staged for source/license review and Windows compatibility testing: $candidate"
Write-Output 'The active third-party/ps-sfta backend has not changed.'
