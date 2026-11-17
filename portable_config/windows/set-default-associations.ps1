# Explicit backend for Windows UserChoice. Scope comes only from media-formats.json.
param([string[]]$Extensions,[string]$ExtensionsCsv)
$ErrorActionPreference='Stop'
# A native parent (including a launcher started by PowerShell 7) can pass a
# PSModulePath without Windows PowerShell's built-in module directory. Resolve
# our built-in dependency from this interpreter, never from an inherited path.
Import-Module (Join-Path $PSHOME 'Modules/Microsoft.PowerShell.Utility/Microsoft.PowerShell.Utility.psd1') -ErrorAction Stop
$runtime=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../cache/runtime'))
[IO.Directory]::CreateDirectory($runtime) | Out-Null
$env:TEMP=$runtime;$env:TMP=$runtime
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
$formats=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'media-formats.json') -Raw | ConvertFrom-Json
$policy=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'shell-policy.json') -Raw | ConvertFrom-Json
$supported=@($formats.image)+@($formats.video)+@($formats.audio)
if($ExtensionsCsv){$Extensions=$ExtensionsCsv.Split(',')}
if(!$Extensions){$Extensions=$supported}
$Extensions=@($Extensions | ForEach-Object {$_.TrimStart('.').ToLowerInvariant()} | Select-Object -Unique)
foreach($ext in $Extensions){if($ext -notin $supported){throw "Unsupported association: $ext"}}
$vendor=Join-Path $PSScriptRoot 'third-party/ps-sfta'
$upstream=Get-Content -LiteralPath (Join-Path $vendor 'UPSTREAM.json') -Raw | ConvertFrom-Json
$script=Join-Path $vendor 'SFTA.ps1'
if((Get-FileHash -LiteralPath $script -Algorithm SHA256).Hash -ne $upstream.sha256){throw 'Pinned UserChoice backend integrity check failed'}
. $script
Add-Type @'
using System;using System.Text;using System.Runtime.InteropServices;
public static class MediaAssociationQuery {
 [DllImport("shlwapi.dll",CharSet=CharSet.Unicode)]static extern int AssocQueryString(uint flags,int str,string assoc,string extra,StringBuilder output,ref uint size);
 public static string Executable(string ext){uint size=32768;var output=new StringBuilder((int)size);return AssocQueryString(0,2,ext,"open",output,ref size)==0?output.ToString():"";}
}
'@
$expected=Join-Path $root 'mpv.exe'
$results=@()
foreach($ext in $Extensions){
    $before=[MediaAssociationQuery]::Executable('.'+$ext)
    if($before -eq $expected){$results+=[pscustomobject]@{extension=$ext;changed=$false;ok=$true;executable=$before};continue}
    $success=$false;$errorText=''
    # The upstream setter also updates association-notification history. Keep
    # those unrelated preferences exactly as they were before this operation.
    $toastPath='Software\Microsoft\Windows\CurrentVersion\ApplicationAssociationToasts'
    $toastKey=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($toastPath)
    $toastBefore=@{}
    foreach($name in $toastKey.GetValueNames()){if($name.EndsWith('_.'+$ext,[StringComparison]::OrdinalIgnoreCase)){$toastBefore[$name]=@($toastKey.GetValue($name),$toastKey.GetValueKind($name))}}
    try {
    # One retry covers crossing the minute boundary used by the UserChoice hash.
    for($attempt=0;$attempt -lt 2 -and !$success;$attempt++){
        try{Set-FTA -ProgId $policy.progId -Extension ('.'+$ext);Start-Sleep -Milliseconds 120;$success=([MediaAssociationQuery]::Executable('.'+$ext) -eq $expected)}catch{$errorText=$_.Exception.Message}
    }
    }finally{
        foreach($name in $toastKey.GetValueNames()){if($name.EndsWith('_.'+$ext,[StringComparison]::OrdinalIgnoreCase) -and !$toastBefore.ContainsKey($name)){$toastKey.DeleteValue($name,$false)}}
        foreach($name in $toastBefore.Keys){$prior=$toastBefore[$name];$toastKey.SetValue($name,$prior[0],$prior[1])}
        $toastKey.Dispose()
    }
    $results+=[pscustomobject]@{extension=$ext;changed=$true;ok=$success;executable=[MediaAssociationQuery]::Executable('.'+$ext);error=$errorText}
}
$report=$results | ConvertTo-Json -Depth 4 -Compress
$statusFolder=Join-Path $PSScriptRoot '../cache/associations'
[IO.Directory]::CreateDirectory($statusFolder) | Out-Null
$report | Set-Content -LiteralPath (Join-Path $statusFolder 'association-backend-status.json') -Encoding UTF8
$report
if(@($results | Where-Object {!$_.ok}).Count){exit 1}
exit 0
