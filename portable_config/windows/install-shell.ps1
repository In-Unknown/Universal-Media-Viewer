param([switch]$Restore, [string[]]$RepairDefaultsFor=@())
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
$statePath=Join-Path $PSScriptRoot 'shell-state.json'
$cu=[Microsoft.Win32.Registry]::CurrentUser
$changes=[Collections.Generic.List[object]]::new()
if(Test-Path $statePath){ foreach($v in (Get-Content $statePath -Raw | ConvertFrom-Json)){ $changes.Add($v) } }
function Save-State { ConvertTo-Json -InputObject @($changes.ToArray()) -Depth 8 | Set-Content -LiteralPath $statePath -Encoding UTF8 }
function Set-Value($key,$name,$value,$kind='String') {
    $prior=@($changes | Where-Object {$_.Key -eq $key -and $_.Name -eq $name})
    $reg=if($key.StartsWith('HKLM\')){[Microsoft.Win32.Registry]::LocalMachine.CreateSubKey($key.Substring(5))}else{$cu.CreateSubKey($key)}
    try {
        if(!$prior.Count){
            $exists=$reg.GetValueNames() -contains $name
            $changes.Add([pscustomobject]@{Key=$key;Name=$name;Existed=$exists;Value=$reg.GetValue($name,$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames);Kind=if($exists){$reg.GetValueKind($name).ToString()}else{'String'};Installed=$value})
            Save-State
        }
        elseif($prior[0].Installed -ne $value){$prior[0].Installed=$value;Save-State}
        $reg.SetValue($name,$value,[Microsoft.Win32.RegistryValueKind]::$kind)
    } finally { $reg.Dispose() }
}
function Remove-Value($key,$name){
    $reg=$cu.OpenSubKey($key,$true);if(!$reg){return}
    try{
        if($reg.GetValueNames() -notcontains $name){return}
        $prior=@($changes | Where-Object {$_.Key -eq $key -and $_.Name -eq $name})
        if(!$prior.Count){$changes.Add([pscustomobject]@{Key=$key;Name=$name;Existed=$true;Value=$reg.GetValue($name);Kind=$reg.GetValueKind($name).ToString();Installed=$null})}
        else{$prior[0].Installed=$null}
        Save-State;$reg.DeleteValue($name,$false)
    }finally{$reg.Dispose()}
}
Add-Type @'
using System; using System.Runtime.InteropServices;
public static class ShellRefresh { [DllImport("shell32.dll")] public static extern void SHChangeNotify(uint e,uint f,IntPtr a,IntPtr b); }
'@
if($Restore){
    foreach($v in $changes){
        $key=if($v.Key.StartsWith('HKLM\')){[Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($v.Key.Substring(5),$true)}else{$cu.OpenSubKey($v.Key,$true)}
        if(!$key){continue}
        try {
            if($key.GetValue($v.Name) -ne $v.Installed){continue}
            if($v.Existed){$value=if($v.Kind -in @('Binary','None')){[byte[]]$v.Value}else{$v.Value};$key.SetValue($v.Name,$value,[Microsoft.Win32.RegistryValueKind]::$($v.Kind))}
            else{$key.DeleteValue($v.Name,$false)}
        }finally{$key.Dispose()}
    }
    [ShellRefresh]::SHChangeNotify(0x08000000,0,[IntPtr]::Zero,[IntPtr]::Zero)
    Write-Output 'Restored registry values still owned by this installation. Default-app choices may need reselecting in Windows Settings.'
    return
}
$formats=Get-Content (Join-Path $PSScriptRoot 'media-formats.json') -Raw | ConvertFrom-Json
$iconClsid='{4B04583F-BEF7-456C-B0DE-CB1826A60E33}'
$coverClsid='{D8E898EE-3B5C-4E66-8A26-F8BD96617131}'
$shellDll=Join-Path $PSScriptRoot 'media-shell-v4.dll'
$thumbClsid='{c5aec3ec-e812-4677-a9a7-4fee1f9aa000}'
$thumbInterface='{e357fccd-a995-4576-b01f-234630154e96}'
$thumbDll=Join-Path $PSScriptRoot 'Icaros-3.3.6/64-bit/IcarosThumbnailProvider.dll'
foreach($path in @($thumbDll,$shellDll,(Join-Path $PSScriptRoot 'cover-worker.exe'))){if(!(Test-Path $path)){throw "Missing $path"}}
foreach($entry in @(@($iconClsid,$shellDll),@($coverClsid,$shellDll),@($thumbClsid,$thumbDll))){
    Set-Value "Software\Classes\CLSID\$($entry[0])\InprocServer32" '' $entry[1]
    Set-Value "Software\Classes\CLSID\$($entry[0])\InprocServer32" 'ThreadingModel' 'Apartment'
}
# The shell's isolated thumbnail surrogate resolves the COM server from the
# machine hive. Extension associations and preferences remain per-user.
Set-Value "HKLM\Software\Classes\CLSID\$thumbClsid\InprocServer32" '' $thumbDll
Set-Value "HKLM\Software\Classes\CLSID\$thumbClsid\InprocServer32" 'ThreadingModel' 'Apartment'
Set-Value "HKLM\Software\Classes\CLSID\$iconClsid\InprocServer32" '' $shellDll
Set-Value "HKLM\Software\Classes\CLSID\$iconClsid\InprocServer32" 'ThreadingModel' 'Apartment'
Set-Value "HKLM\Software\Classes\CLSID\$coverClsid\InprocServer32" '' $shellDll
Set-Value "HKLM\Software\Classes\CLSID\$coverClsid\InprocServer32" 'ThreadingModel' 'Apartment'
# This small adapter needs IInitializeWithItem's full path. All source-media
# decoding still happens in timeout-controlled external helper processes.
Set-Value "HKLM\Software\Classes\CLSID\$coverClsid" 'DisableProcessIsolation' 1 'DWord'
Set-Value "Software\Classes\CLSID\$coverClsid" 'DisableProcessIsolation' 1 'DWord'
foreach($exe in @('ffmpeg','ffprobe')){$resolved=Get-Command "$exe.exe" -ErrorAction SilentlyContinue;if($resolved){Set-Value 'Software\mpv-viewer' $exe $resolved.Source}}
# Keep one stable application identity when the supported-format list changes.
# Do not rewrite or delete valid Windows UserChoice entries.
Set-Value 'Software\Policies\Microsoft\Windows\Explorer' 'NoNewAppAlert' 1 'DWord'
Set-Value 'Software\Icaros' 'FrameThresh' 8 'DWord'
Set-Value 'Software\Icaros' 'UseCoverArt' 1 'DWord'
Set-Value 'Software\Icaros' 'Offset' 25 'DWord'
Set-Value 'Software\Icaros' 'Cache' 0 'DWord'
$command='"'+(Join-Path $root 'mpv.exe')+'" -- "%1"'
$capability='Software\mpv-viewer\Capabilities'
Set-Value 'Software\RegisteredApplications' 'mpv Viewer' $capability
Set-Value $capability 'ApplicationName' 'mpv Viewer'
Set-Value $capability 'ApplicationDescription' 'Image, video and audio viewer'
Set-Value 'Software\Classes\Applications\mpv.exe\shell\open\command' '' $command
foreach($kind in @('image','video','audio')){
    $prog="io.mpv.$kind"
    $ico='"'+(Join-Path $root "portable_config/icons/$kind.ico")+'",0'
    Set-Value "Software\Classes\$prog" '' "mpv $kind"
    Set-Value "Software\Classes\$prog\DefaultIcon" '' $ico
    Set-Value "Software\Classes\$prog\shell\open\command" '' $command
    Set-Value "Software\Classes\$prog" 'NoOpenWith' ''
    foreach($ext in $formats.$kind){
        $key="Software\Classes\.$ext"
        Set-Value $key 'mpv-viewer-kind' $kind
        Set-Value $key 'PerceivedType' $kind
        Set-Value "$key\OpenWithProgids" 'io.mpv.file' ''
        Remove-Value "$key\OpenWithProgids" $prog
        Remove-Value "Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\.$ext\OpenWithProgids" $prog
        Set-Value 'Software\Classes\Applications\mpv.exe\SupportedTypes' ".$ext" ''
        Set-Value "$capability\FileAssociations" ".$ext" 'io.mpv.file'
        foreach($identity in @('io.mpv.file',$prog,'Applications\mpv.exe')){Set-Value 'Software\Microsoft\Windows\CurrentVersion\ApplicationAssociationToasts' ($identity+'_.'+$ext) 1 'DWord'}
        # Preserve explicit choices for other applications. Repair requested
        # JPEG aliases below; existing mpv choices retain their shared ProgID.
        $existing=[Microsoft.Win32.Registry]::ClassesRoot.OpenSubKey(".$ext")
        $default=if($existing){$existing.GetValue('');$existing.Dispose()}else{''}
        if(!$default -or $default -match '^(io\.mpv\.|mpv\.exe)') { Set-Value $key '' 'io.mpv.file' }
        # Standard Windows image providers are kept for common raster formats.
        $nativeImage=$kind -eq 'image' -and $ext -in @('bmp','dib','gif','jpe','jpeg','jpg','jfif','jif','jfi','png','tif','tiff')
        $provider=if($nativeImage){'{C7657C4A-9F68-40fa-A4DF-96BC08EB3551}'}else{$coverClsid}
        if($ext -eq 'svg' -and (Test-Path (Join-Path $PSScriptRoot 'resvg-shell/server.dll'))){$provider='{4432C229-DFD0-4B18-8C4D-F58932AF6105}'}
        foreach($shellKey in @("$key\shellex\$thumbInterface","Software\Classes\SystemFileAssociations\.$ext\shellex\$thumbInterface")){
            Set-Value $shellKey '' $provider
        }
    }
}
foreach($prog in @('io.mpv.file','io.mpv.image','io.mpv.video','io.mpv.audio','mpv.exe','Applications\mpv.exe')){
    Set-Value "Software\Classes\$prog\shellex\IconHandler" '' $iconClsid
    Set-Value "Software\Classes\$prog\DefaultIcon" '' '%1'
}
Set-Value 'Software\Classes\io.mpv.file\shell\open\command' '' $command
foreach($ext in $RepairDefaultsFor){
    if($ext -notin $formats.image){throw "Default repair is limited to registered image formats: $ext"}
    $choice="Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\.$ext\UserChoice"
    $key=$cu.OpenSubKey($choice)
    if($key){
        $backup=Join-Path $PSScriptRoot "userchoice-$ext-before.reg"
        $key.Dispose()
        if(!(Test-Path $backup)){& reg.exe export "HKCU\$choice" $backup /y | Out-Null;if($LASTEXITCODE){throw 'Default-choice backup failed'}}
        $cu.DeleteSubKeyTree($choice,$false)
        $remaining=$cu.OpenSubKey($choice)
        if($remaining){$remaining.Dispose();Write-Warning "Windows protects .$ext UserChoice. Select mpv Viewer in Open with > Always use this app; registration alone cannot replace that choice."}
    }
    Set-Value "Software\Classes\.$ext" '' 'io.mpv.file'
}
[ShellRefresh]::SHChangeNotify(0x08000000,0,[IntPtr]::Zero,[IntPtr]::Zero)
Write-Output ('Installed category icons and thumbnail providers for '+(@($formats.image).Count+@($formats.video).Count+@($formats.audio).Count)+' extensions. Registry backup: '+$statePath)
