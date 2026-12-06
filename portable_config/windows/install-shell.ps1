param([switch]$Restore, [string[]]$RepairDefaultsFor=@(), [switch]$SmallIconsOnly, [string[]]$ThumbnailExtensions=@(), [switch]$MediaOpenPolicyOnly)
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
public static class ShellRefresh {
 [DllImport("shell32.dll")] public static extern void SHChangeNotify(uint e,uint f,IntPtr a,IntPtr b);
 [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern IntPtr SendMessageTimeout(IntPtr hwnd,uint msg,UIntPtr wParam,string lParam,uint flags,uint timeout,out UIntPtr result);
 public static void AttachmentPolicyChanged(){UIntPtr result;SendMessageTimeout(new IntPtr(0xffff),0x001a,UIntPtr.Zero,"Policy",2,2000,out result);}
}
'@
if($Restore){
    & (Join-Path $PSScriptRoot 'explorer-alert-policy.ps1') -Mode Release
    foreach($v in $changes){
        $key=if($v.Key.StartsWith('HKLM\')){[Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($v.Key.Substring(5),$true)}else{$cu.OpenSubKey($v.Key,$true)}
        if(!$key){continue}
        try {
            if($key.GetValue($v.Name) -ne $v.Installed){continue}
            if($v.Existed -and $null -ne $v.Value){
                $value=$v.Value
                if($v.Kind -in @('Binary','None')){$value=[byte[]]@($v.Value)}
                $key.SetValue($v.Name,$value,[Microsoft.Win32.RegistryValueKind]::$($v.Kind))
            }
            else{$key.DeleteValue($v.Name,$false)}
        }finally{$key.Dispose()}
    }
    [ShellRefresh]::SHChangeNotify(0x08000000,0,[IntPtr]::Zero,[IntPtr]::Zero)
    [ShellRefresh]::AttachmentPolicyChanged()
    Write-Output 'Restored registry values still owned by this installation. Default-app choices may need reselecting in Windows Settings.'
    return
}
$formats=Get-Content (Join-Path $PSScriptRoot 'media-formats.json') -Raw | ConvertFrom-Json
if(!$ThumbnailExtensions.Count -and !$SmallIconsOnly){
    # Attachment Manager uses extension risk for Internet-zone files. This
    # per-user media list preserves existing entries and the uninstall journal.
    $riskPath='Software\Microsoft\Windows\CurrentVersion\Policies\Associations'
    $riskKey=$cu.OpenSubKey($riskPath)
    $currentRisk=if($riskKey){try{[string]$riskKey.GetValue('LowRiskFileTypes','')}finally{$riskKey.Dispose()}}else{''}
    $riskTypes=@($currentRisk.Split(';') | Where-Object {$_})
    $mediaExtensions=@($formats.image)+@($formats.video)+@($formats.audio)
    foreach($extension in $mediaExtensions){
        if($extension -notmatch '^[a-z0-9-]+$'){throw 'Invalid media extension in media-formats.json'}
        $suffix='.'+$extension
        if($suffix -notin $riskTypes){$riskTypes+=$suffix}
    }
    Set-Value $riskPath 'LowRiskFileTypes' ($riskTypes -join ';')
    [ShellRefresh]::AttachmentPolicyChanged()
    if($MediaOpenPolicyOnly){
        [ShellRefresh]::SHChangeNotify(0x08000000,0,[IntPtr]::Zero,[IntPtr]::Zero)
        Write-Output ('Updated Attachment Manager media policy: '+$mediaExtensions.Count+' formats')
        return
    }
}
$shellPolicy=Get-Content (Join-Path $PSScriptRoot 'shell-policy.json') -Raw | ConvertFrom-Json
if($ThumbnailExtensions.Count){
    # Repair selected missing thumbnail hooks using existing COM registration.
    # Keep this independent of protected default-app choices and icon handlers.
    $registered=[Microsoft.Win32.Registry]::ClassesRoot.OpenSubKey("CLSID\$($shellPolicy.thumbnailHandler)\InprocServer32")
    if(!$registered){throw 'Install the thumbnail COM provider first'}
    try{if($registered.GetValue('') -ne (Join-Path $PSScriptRoot $shellPolicy.thumbnailProviderPath)){throw 'Thumbnail provider belongs to another installation'}}finally{$registered.Dispose()}
    foreach($extension in $ThumbnailExtensions){
        $ext=$extension.TrimStart('.').ToLowerInvariant()
        if($ext -notin @($formats.image)+@($formats.video)+@($formats.audio)){throw "Unsupported extension: $extension"}
        $provider=if($ext -in $shellPolicy.nativeImageExtensions){$shellPolicy.nativeImageThumbnailHandler}else{$shellPolicy.thumbnailHandler}
        if($ext -eq 'svg' -and (Test-Path (Join-Path $PSScriptRoot $shellPolicy.svgProviderPath))){$provider=$shellPolicy.svgThumbnailHandler}
        foreach($base in @("Software\Classes\.$ext","Software\Classes\SystemFileAssociations\.$ext")){
            Set-Value "$base\shellex\$($shellPolicy.thumbnailInterface)" '' $provider
            Set-Value $base 'TypeOverlay' ''
        }
    }
    [ShellRefresh]::SHChangeNotify(0x08000000,0,[IntPtr]::Zero,[IntPtr]::Zero)
    Write-Output ('Updated thumbnail hooks: '+($ThumbnailExtensions -join ', '))
    return
}
$iconClsid=$shellPolicy.iconHandler
$iconDll=Join-Path $PSScriptRoot $shellPolicy.iconProviderPath
if(!(Test-Path -LiteralPath $iconDll)){throw "Missing $iconDll"}
Set-Value "Software\Classes\CLSID\$iconClsid\InprocServer32" '' $iconDll
Set-Value "Software\Classes\CLSID\$iconClsid\InprocServer32" 'ThreadingModel' 'Apartment'
Set-Value "HKLM\Software\Classes\CLSID\$iconClsid\InprocServer32" '' $iconDll
Set-Value "HKLM\Software\Classes\CLSID\$iconClsid\InprocServer32" 'ThreadingModel' 'Apartment'
foreach($kind in @('image','video','audio')){
    foreach($ext in $formats.$kind){
        # Extension-level handlers also cover non-mpv UserChoice associations.
        # Do not change the protected choice or other applications' ProgIDs.
        Set-Value "Software\Classes\.$ext\shellex\IconHandler" '' $iconClsid
        Set-Value "Software\Classes\SystemFileAssociations\.$ext\shellex\IconHandler" '' $iconClsid
    }
}
foreach($prog in @('io.mpv.file','io.mpv.image','io.mpv.video','io.mpv.audio','umv.exe','Applications\umv.exe')){
    Set-Value "Software\Classes\$prog\shellex\IconHandler" '' $iconClsid
    Set-Value "Software\Classes\$prog\DefaultIcon" '' '%1'
}
if($SmallIconsOnly){
    [ShellRefresh]::SHChangeNotify(0x08000000,0x1000,[IntPtr]::Zero,[IntPtr]::Zero)
    Write-Output 'Updated small-icon handlers; default applications and thumbnail providers unchanged.'
    return
}
$coverClsid=$shellPolicy.thumbnailHandler
$shellDll=Join-Path $PSScriptRoot $shellPolicy.thumbnailProviderPath
$thumbClsid='{c5aec3ec-e812-4677-a9a7-4fee1f9aa000}'
$thumbInterface=$shellPolicy.thumbnailInterface
$thumbDll=Join-Path $PSScriptRoot 'Icaros-3.3.6/64-bit/IcarosThumbnailProvider.dll'
foreach($path in @($thumbDll,$shellDll,(Join-Path $PSScriptRoot 'cover-worker.exe'))){if(!(Test-Path $path)){throw "Missing $path"}}
foreach($entry in @(@($iconClsid,$iconDll),@($coverClsid,$shellDll),@($thumbClsid,$thumbDll))){
    Set-Value "Software\Classes\CLSID\$($entry[0])\InprocServer32" '' $entry[1]
    Set-Value "Software\Classes\CLSID\$($entry[0])\InprocServer32" 'ThreadingModel' 'Apartment'
}
# The shell's isolated thumbnail surrogate resolves the COM server from the
# machine hive. Extension associations and preferences remain per-user.
Set-Value "HKLM\Software\Classes\CLSID\$thumbClsid\InprocServer32" '' $thumbDll
Set-Value "HKLM\Software\Classes\CLSID\$thumbClsid\InprocServer32" 'ThreadingModel' 'Apartment'
Set-Value "HKLM\Software\Classes\CLSID\$iconClsid\InprocServer32" '' $iconDll
Set-Value "HKLM\Software\Classes\CLSID\$iconClsid\InprocServer32" 'ThreadingModel' 'Apartment'
Set-Value "HKLM\Software\Classes\CLSID\$coverClsid\InprocServer32" '' $shellDll
Set-Value "HKLM\Software\Classes\CLSID\$coverClsid\InprocServer32" 'ThreadingModel' 'Apartment'
# This small adapter needs IInitializeWithItem's full path. All source-media
# decoding still happens in timeout-controlled external helper processes.
Set-Value "HKLM\Software\Classes\CLSID\$coverClsid" 'DisableProcessIsolation' 1 'DWord'
Set-Value "Software\Classes\CLSID\$coverClsid" 'DisableProcessIsolation' 1 'DWord'
foreach($exe in @('ffmpeg','ffprobe')){$resolved=Join-Path $PSScriptRoot ('ffmpeg/bin/'+$exe+'.exe');if(Test-Path -LiteralPath $resolved){Set-Value 'Software\mpv-viewer' $exe $resolved}}
# Keep one stable application identity when the supported-format list changes.
# Do not rewrite or delete valid Windows UserChoice entries.
Set-Value 'Software\Icaros' 'FrameThresh' 8 'DWord'
Set-Value 'Software\Icaros' 'UseCoverArt' 1 'DWord'
Set-Value 'Software\Icaros' 'Offset' 25 'DWord'
Set-Value 'Software\Icaros' 'Cache' 0 'DWord'
$command='"'+(Join-Path $root 'umv.exe')+'" -- "%1"'
$capability='Software\mpv-viewer\Capabilities'
$appName='通用媒体视听器'
Set-Value 'Software\RegisteredApplications' $appName $capability
$registered=$cu.OpenSubKey('Software\RegisteredApplications')
if($registered){try{$legacy=[string]$registered.GetValue('mpv Viewer')}finally{$registered.Dispose()};if($legacy -eq $capability){Remove-Value 'Software\RegisteredApplications' 'mpv Viewer'}}
Set-Value $capability 'ApplicationName' $appName
Set-Value $capability 'ApplicationDescription' 'Universal Media Viewer (UMV)'
Set-Value 'Software\Classes\Applications\umv.exe\shell\open\command' '' $command
Set-Value 'Software\Classes\io.mpv.file' '' $appName
# Explorer resolves the friendly application name on the selected ProgID.
# Old UserChoice entries can still legitimately use any of our category IDs.
foreach($id in @('io.mpv.file','io.mpv.image','io.mpv.video','io.mpv.audio','umv.exe','Applications\umv.exe')){
    Set-Value "Software\Classes\$id\Application" 'ApplicationName' $appName
}
Set-Value 'Software\Classes\Applications\umv.exe' 'FriendlyAppName' $appName
Set-Value 'Software\Classes\io.mpv.file' 'FriendlyAppName' $appName
foreach($kind in @('image','video','audio')){
    $prog="io.mpv.$kind"
    $ico='"'+(Join-Path $root "portable_config/icons/$kind.ico")+'",0'
    Set-Value "Software\Classes\$prog" '' "UMV $kind"
    Set-Value "Software\Classes\$prog\DefaultIcon" '' $ico
    Set-Value "Software\Classes\$prog\shell\open\command" '' $command
    Set-Value "Software\Classes\$prog" 'NoOpenWith' ''
    foreach($ext in $formats.$kind){
        $key="Software\Classes\.$ext"
        Set-Value $key 'mpv-viewer-kind' $kind
        Set-Value $key 'PerceivedType' $kind
        # The provider composites our stream-aware badge. Suppress Explorer's app badge.
        Set-Value $key 'TypeOverlay' ''
        Set-Value "Software\Classes\SystemFileAssociations\.$ext" 'TypeOverlay' ''

        Set-Value "$key\OpenWithProgids" 'io.mpv.file' ''
        Remove-Value "$key\OpenWithProgids" $prog
        Remove-Value "Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\.$ext\OpenWithProgids" $prog
        Set-Value 'Software\Classes\Applications\umv.exe\SupportedTypes' ".$ext" ''
        Set-Value "$capability\FileAssociations" ".$ext" 'io.mpv.file'
        # Preserve explicit choices for other applications. Repair requested
        # JPEG aliases below; existing mpv choices retain their shared ProgID.
        $existing=[Microsoft.Win32.Registry]::ClassesRoot.OpenSubKey(".$ext")
        $default=if($existing){$existing.GetValue('');$existing.Dispose()}else{''}
        if(!$default -or $default -match '^(io\.mpv\.|mpv\.exe)') { Set-Value $key '' 'io.mpv.file' }
        # Standard Windows image providers are kept for common raster formats.
        $nativeImage=$kind -eq 'image' -and $ext -in $shellPolicy.nativeImageExtensions
        $provider=if($nativeImage){$shellPolicy.nativeImageThumbnailHandler}else{$coverClsid}
        if($ext -eq 'svg' -and (Test-Path (Join-Path $PSScriptRoot $shellPolicy.svgProviderPath))){$provider=$shellPolicy.svgThumbnailHandler}
        foreach($shellKey in @("$key\shellex\$thumbInterface","Software\Classes\SystemFileAssociations\.$ext\shellex\$thumbInterface")){
            Set-Value $shellKey '' $provider
        }
    }
}
foreach($prog in @('io.mpv.file','io.mpv.image','io.mpv.video','io.mpv.audio','umv.exe','Applications\umv.exe')){
    Set-Value "Software\Classes\$prog\shellex\IconHandler" '' $iconClsid
    Set-Value "Software\Classes\$prog\DefaultIcon" '' '%1'
}
Set-Value 'Software\Classes\io.mpv.file\shell\open\command' '' $command
# One Shell selection arrives as an IDataObject, even above Explorer's
# per-document verb limit. The target starts one process per filesystem item.
$openSelection=$shellPolicy.openSelection
Set-Value "Software\Classes\CLSID\$openSelection\InprocServer32" '' $iconDll
Set-Value "Software\Classes\CLSID\$openSelection\InprocServer32" 'ThreadingModel' 'Apartment'
foreach($id in $shellPolicy.acceptedProgIds){
    Set-Value "Software\Classes\$id\shell\open" 'MultiSelectModel' 'Player'
    Set-Value "Software\Classes\$id\shell\open\DropTarget" 'CLSID' $openSelection
}
& (Join-Path $PSScriptRoot 'repair-taskbar-shortcuts.ps1')
if($RepairDefaultsFor.Count){
    & (Join-Path $PSScriptRoot 'set-default-associations.ps1') -Extensions $RepairDefaultsFor
    if($LASTEXITCODE -ne 0){throw 'Default backend verification failed'}
}
& (Join-Path $PSScriptRoot 'cover-worker.exe') --repair-content-cache
if($LASTEXITCODE){throw 'Content cache upgrade failed'}
& (Join-Path $PSScriptRoot 'cover-worker.exe') --repair-image-icons
if($LASTEXITCODE){Write-Warning 'Some old cached image icons could not be refreshed; file associations were registered.'}
& (Join-Path $PSScriptRoot 'explorer-alert-policy.ps1') -Mode Acquire
[ShellRefresh]::SHChangeNotify(0x08000000,0,[IntPtr]::Zero,[IntPtr]::Zero)
Write-Output ('Installed category icons and thumbnail providers for '+(@($formats.image).Count+@($formats.video).Count+@($formats.audio).Count)+' extensions. Registry backup: '+$statePath)
