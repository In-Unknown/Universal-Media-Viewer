param([switch]$Restore,[switch]$RepairDefaults)
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
$statePath=Join-Path $PSScriptRoot 'media-source-shell-state.json'
$cu=[Microsoft.Win32.Registry]::CurrentUser
$changes=[Collections.Generic.List[object]]::new()
if(Test-Path -LiteralPath $statePath){foreach($entry in (Get-Content -LiteralPath $statePath -Raw | ConvertFrom-Json)){$changes.Add($entry)}}
function Save-State {ConvertTo-Json -InputObject @($changes.ToArray()) -Depth 6 | Set-Content -LiteralPath $statePath -Encoding UTF8}
function Set-SourceValue($path,$name,$value){
    $key=$cu.CreateSubKey($path)
    try {
        $prior=@($changes | Where-Object {$_.Key -eq $path -and $_.Name -eq $name})
        if(!$prior.Count){$exists=$key.GetValueNames() -contains $name;$changes.Add([pscustomobject]@{Key=$path;Name=$name;Existed=$exists;Value=$key.GetValue($name);Kind=if($exists){$key.GetValueKind($name).ToString()}else{'String'};Installed=$value});Save-State}
        else{$prior[0].Installed=$value;Save-State}
        $key.SetValue($name,$value,[Microsoft.Win32.RegistryValueKind]::String)
    }finally{$key.Dispose()}
}
if($Restore){
    foreach($entry in $changes){
        $key=$cu.OpenSubKey($entry.Key,$true);if(!$key){continue}
        try{if($key.GetValue($entry.Name) -ne $entry.Installed){continue};if($entry.Existed){$key.SetValue($entry.Name,$entry.Value,[Microsoft.Win32.RegistryValueKind]::$($entry.Kind))}else{$key.DeleteValue($entry.Name,$false)}}finally{$key.Dispose()}
    }
}else{
    if(!(Test-Path -LiteralPath (Join-Path $PSScriptRoot 'media-source.exe'))){throw 'Build media-source.exe first'}
    $command='"'+(Join-Path $root 'mpv.exe')+'" -- "%1"'
    $key=[Microsoft.Win32.Registry]::ClassesRoot.OpenSubKey('io.mpv.file\shell\open\command')
    $existing=if($key){$value=$key.GetValue('');$key.Dispose();$value}else{''}
    if($existing -and $existing -ne $command){throw "The registered mpv command differs from this installation: $existing"}
    if(!$existing){Set-SourceValue 'Software\Classes\io.mpv.file\shell\open\command' '' $command}
    Set-SourceValue 'Software\Classes\.ncm' '' 'io.mpv.file'
    Set-SourceValue 'Software\Classes\.ncm' 'PerceivedType' 'audio'
    Set-SourceValue 'Software\Classes\.ncm' 'mpv-viewer-kind' 'audio'
    Set-SourceValue 'Software\Classes\.ncm' 'Content Type' 'audio/x-ncm'
    Set-SourceValue 'Software\Classes\.ncm' 'TypeOverlay' ''
    Set-SourceValue 'Software\Classes\.ncm\OpenWithProgids' 'io.mpv.file' ''
    Set-SourceValue 'Software\Classes\Applications\mpv.exe\SupportedTypes' '.ncm' ''
    Set-SourceValue 'Software\mpv-viewer\Capabilities\FileAssociations' '.ncm' 'io.mpv.file'
    $policy=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'shell-policy.json') -Raw | ConvertFrom-Json
    $handlers=@{IconHandler=$policy.iconHandler}
    $handlers[$policy.thumbnailInterface]=$policy.thumbnailHandler
    foreach($handler in $handlers.GetEnumerator()){
        $key=[Microsoft.Win32.Registry]::ClassesRoot.OpenSubKey("CLSID\$($handler.Value)\InprocServer32")
        if($key){$key.Dispose();foreach($base in @('Software\Classes\.ncm','Software\Classes\SystemFileAssociations\.ncm')){Set-SourceValue "$base\shellex\$($handler.Key)" '' $handler.Value}}
    }
    if($RepairDefaults){
        & (Join-Path $PSScriptRoot 'set-default-associations.ps1') -Extensions ncm
        if($LASTEXITCODE -ne 0){throw 'NCM default backend verification failed'}
    }
}
Add-Type @'
using System;using System.Runtime.InteropServices;
public static class MediaSourceShellRefresh{[DllImport("shell32.dll")]public static extern void SHChangeNotify(uint e,uint f,IntPtr a,IntPtr b);}
'@
[MediaSourceShellRefresh]::SHChangeNotify(0x08000000,0,[IntPtr]::Zero,[IntPtr]::Zero)
$choice=$cu.OpenSubKey('Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\.ncm\UserChoice')
$choiceValue=if($choice){$v=$choice.GetValue('ProgId');$choice.Dispose();$v}else{$null}
[pscustomobject]@{restored=[bool]$Restore;extension='.ncm';default='io.mpv.file';userChoice=$choiceValue;backup=$statePath} | ConvertTo-Json
