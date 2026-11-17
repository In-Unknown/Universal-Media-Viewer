# Remove only obsolete registry values whose ownership is evidenced by the
# installation journal. Shared dependencies and other applications are kept.
function Test-OwnedRegistryTree($hive,[string]$path,$entries){
    $key=$hive.OpenSubKey($path);if(!$key){return $true}
    try{
        foreach($name in $key.GetValueNames()){
            $entry=@($entries | Where-Object {$_.Path -eq $path -and $_.Name -eq $name})
            if($entry.Count -ne 1 -or $key.GetValue($name) -ne $entry[0].Installed){return $false}
        }
        foreach($child in $key.GetSubKeyNames()){
            $childPath=$path+'\'+$child
            if(!@($entries | Where-Object {$_.Path -eq $childPath -or $_.Path.StartsWith($childPath+'\',[StringComparison]::OrdinalIgnoreCase)}).Count){return $false}
            if(!(Test-OwnedRegistryTree $hive $childPath $entries)){return $false}
        }
        return $true
    }finally{$key.Dispose()}
}
function Remove-ObsoleteShellRegistration([string]$Directory,$Policy){
    $journal=Join-Path $Directory 'shell-state.json';$removed=@();$skipped=@()
    if(!(Test-Path -LiteralPath $journal)){return @{removed=$removed;skipped=@('No installation journal; legacy cleanup skipped')}}
    $entries=Get-Content -LiteralPath $journal -Raw | ConvertFrom-Json
    $keep=@($Policy.iconHandler,$Policy.thumbnailHandler,$Policy.svgThumbnailHandler,'{c5aec3ec-e812-4677-a9a7-4fee1f9aa000}')
    foreach($scope in @('HKCU','HKLM')){
        $hive=if($scope -eq 'HKLM'){[Microsoft.Win32.Registry]::LocalMachine}else{[Microsoft.Win32.Registry]::CurrentUser}
        $scoped=@($entries | Where-Object {if($scope -eq 'HKLM'){$_.Key.StartsWith('HKLM\')}else{!$_.Key.StartsWith('HKLM\')}} | ForEach-Object {[pscustomobject]@{Path=if($scope -eq 'HKLM'){$_.Key.Substring(5)}else{$_.Key};Name=$_.Name;Installed=$_.Installed;Existed=$_.Existed;Value=$_.Value;Kind=$_.Kind}})
        $classes=@($scoped | Where-Object {$_.Path -match '^Software\\Classes\\CLSID\\(\{[^}]+\})\\InprocServer32$' -and $_.Name -eq ''})
        foreach($entry in $classes){
            $id=$entry.Path.Split('\')[3];if($id -in $keep){continue}
            $root='Software\Classes\CLSID\'+$id
            $key=$hive.OpenSubKey($entry.Path);if(!$key){continue}
            try{$dll=[string]$key.GetValue('')}finally{$key.Dispose()}
            if(!$dll.StartsWith($Directory.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase) -or $dll -ne $entry.Installed){$skipped+="$scope\$root (owner differs)";continue}
            $tree=@($scoped | Where-Object {$_.Path -eq $root -or $_.Path.StartsWith($root+'\',[StringComparison]::OrdinalIgnoreCase)})
            if(@($tree | Where-Object Existed).Count -or !(Test-OwnedRegistryTree $hive $root $tree)){$skipped+="$scope\$root (pre-existing or changed)";continue}
            $hive.DeleteSubKeyTree($root,$false);$removed+="$scope\$root"
        }
    }
    # This player no longer imposes a global new-application notification policy.
    $policyPath='Software\Policies\Microsoft\Windows\Explorer'
    $prior=@($entries | Where-Object {$_.Key -eq $policyPath -and $_.Name -eq 'NoNewAppAlert'})
    $key=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($policyPath,$true)
    if($key){try{if($prior.Count -eq 1 -and $key.GetValue('NoNewAppAlert') -eq $prior[0].Installed){
        if($prior[0].Existed){$key.SetValue('NoNewAppAlert',$prior[0].Value,[Microsoft.Win32.RegistryValueKind]::$($prior[0].Kind))}else{$key.DeleteValue('NoNewAppAlert',$false)}
        $removed+='HKCU\'+$policyPath+'\NoNewAppAlert'
    }}finally{$key.Dispose()}}
    $toastPath='Software\Microsoft\Windows\CurrentVersion\ApplicationAssociationToasts'
    $key=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($toastPath,$true)
    if($key){try{foreach($name in $key.GetValueNames()){
        $owned=$false;foreach($id in $Policy.acceptedProgIds){if($name.StartsWith($id+'_.',[StringComparison]::OrdinalIgnoreCase)){$owned=$true;break}}
        if(!$owned){continue}
        $prior=@($entries | Where-Object {$_.Key -eq $toastPath -and $_.Name -eq $name})
        if($prior.Count -eq 1 -and $prior[0].Existed){
            if($key.GetValue($name) -eq $prior[0].Installed){$key.SetValue($name,$prior[0].Value,[Microsoft.Win32.RegistryValueKind]::$($prior[0].Kind));$removed+="HKCU\$toastPath\$name (restored)"}
        }elseif($key.GetValue($name) -in @(0,1)){$key.DeleteValue($name,$false);$removed+="HKCU\$toastPath\$name"}
    }}finally{$key.Dispose()}}
    return @{removed=$removed;skipped=$skipped}
}
Export-ModuleMember -Function Remove-ObsoleteShellRegistration
