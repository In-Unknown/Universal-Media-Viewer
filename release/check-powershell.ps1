$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$paths=@(Get-ChildItem -LiteralPath (Join-Path $root 'release') -Filter '*.ps1' -File)+
       @(Get-ChildItem -LiteralPath (Join-Path $root 'portable_config/windows') -Filter '*.ps1' -File)
$failed=$false
foreach($path in $paths){
    $tokens=$null;$errors=$null
    [System.Management.Automation.Language.Parser]::ParseFile($path.FullName,[ref]$tokens,[ref]$errors)|Out-Null
    foreach($issue in $errors){
        [Console]::Error.WriteLine(('{0}:{1}: {2}' -f $path.Name,$issue.Extent.StartLineNumber,$issue.ErrorId))
        $failed=$true
    }
}
if($failed){exit 1}
Write-Output ('PASS Windows PowerShell syntax: '+$paths.Count+' scripts')
