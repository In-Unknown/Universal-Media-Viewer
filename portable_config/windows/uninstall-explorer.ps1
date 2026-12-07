param([string]$ManifestHash='',[string]$PortableRoot='',[hashtable]$LockedFiles=@{},[switch]$DeferDesktopRestart)
$ErrorActionPreference = 'Stop'
$root = [IO.Directory]::GetParent([IO.Directory]::GetParent($PSScriptRoot).FullName).FullName
if($PortableRoot){
    $root=[IO.Path]::GetFullPath($PortableRoot)
    if(!$LockedFiles.Count -or $root -eq [IO.Path]::GetPathRoot($root) -or
       [IO.File]::Exists((Join-Path $root 'umv.exe'))){return}
}
$session = [Diagnostics.Process]::GetCurrentProcess().SessionId
$explorer = Join-Path $env:SystemRoot 'explorer.exe'
$surrogates = @("$env:SystemRoot\System32\dllhost.exe","$env:SystemRoot\SysWOW64\dllhost.exe")

Add-Type @'
using System;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
public static class UmvShellCleanup {
    [DllImport("user32.dll")] public static extern IntPtr GetShellWindow();
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    static extern SafeFileHandle CreateFile(string path, uint access, uint share, IntPtr sa, uint how, uint flags, IntPtr template);
    public static int ProbeDelete(string path) {
        using (var h = CreateFile(path, 0x10000, 7, IntPtr.Zero, 3, 0x02000000, IntPtr.Zero))
            return h.IsInvalid ? Marshal.GetLastWin32Error() : 0;
    }
}
'@

function Resolve-OwnedFile($relative) {
    if([IO.Path]::IsPathRooted($relative) -or ($relative -split '[/\\]') -contains '..' -or $relative.Contains(':')){
        throw 'Invalid installed path'
    }
    $path=[IO.Path]::GetFullPath((Join-Path $root $relative))
    if(!$path.StartsWith(($root.TrimEnd('\')+'\'),[StringComparison]::OrdinalIgnoreCase)){throw 'File outside installation'}
    for($p=$path; $p -ne $root; $p=[IO.Path]::GetDirectoryName($p)){
        if([IO.File]::Exists($p) -or [IO.Directory]::Exists($p)){
            if(([IO.File]::GetAttributes($p) -band [IO.FileAttributes]::ReparsePoint) -ne 0){return}
        }
    }
    return $path
}

# Try Shell modules even when their image sections allow opening a DELETE handle.
# The signed-in user's Explorer can also hold an ordinary file/preview handle.
$providers=@('portable_config/windows/media-shell-v12.dll','portable_config/windows/Icaros-3.3.6/64-bit/IcarosThumbnailProvider.dll',
    'portable_config/windows/resvg-shell/server.dll','portable_config/windows/viewer-taskbar-group-v3.dll')
$relativeFiles=$providers
if($PortableRoot){$relativeFiles=$LockedFiles.Keys}
if($ManifestHash -and [IO.File]::Exists((Join-Path $root 'RELEASE-MANIFEST.json'))){
    $manifest=Join-Path $root 'RELEASE-MANIFEST.json'
    $raw=[IO.File]::ReadAllBytes($manifest)
    $sha=[Security.Cryptography.SHA256]::Create()
    try {$digest=[BitConverter]::ToString($sha.ComputeHash($raw)).Replace('-','')}finally{$sha.Dispose()}
    if($digest -eq $ManifestHash){
        $relativeFiles=@(([Text.Encoding]::UTF8.GetString($raw) | ConvertFrom-Json).files.PSObject.Properties.Name) + 'RELEASE-MANIFEST.json'
    }else{
        Write-Warning '安装清单已更改，仅预先清理内置的 Shell 组件。'
    }
}
$pending=[Collections.Generic.List[string]]::new()
$folders=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
# Cache and watch history are created after installation. Queue their actual
# contents for deletion; remove directory links themselves without following them.
$runtimeDirs=[Collections.Generic.List[string]]::new()
function Queue-RuntimeItem([IO.FileSystemInfo]$item) {
    if(!($item.Attributes -band [IO.FileAttributes]::Directory)){
        $pending.Add($item.FullName)
        return
    }
    if(!($item.Attributes -band [IO.FileAttributes]::ReparsePoint)){
        foreach($child in $item.EnumerateFileSystemInfos()){Queue-RuntimeItem $child}
    }
    $runtimeDirs.Add($item.FullName)
}
if(!$PortableRoot){
    foreach($relative in @('portable_config/cache','portable_config/watch_later',
        'portable_config/windows/shell-state.json','portable_config/windows/media-source-shell-state.json',
        'portable_config/windows/installation-mode.flag')){
        $parent=Resolve-OwnedFile ([IO.Path]::GetDirectoryName($relative))
        if(!$parent){continue}
        try {$item=Get-Item -LiteralPath (Join-Path $parent ([IO.Path]::GetFileName($relative))) -Force -ErrorAction Stop}
        catch [Management.Automation.ItemNotFoundException] {continue}
        Queue-RuntimeItem $item
    }
}
foreach($relative in $relativeFiles){
    $path=Resolve-OwnedFile $relative
    if(!$path){continue}
    $dir=[IO.Path]::GetDirectoryName($path)
    while($dir -and $folders.Add($dir) -and $dir -ne $root){$dir=[IO.Path]::GetDirectoryName($dir)}
    if(![IO.File]::Exists($path)){continue}
    if($relative -in $providers -or [UmvShellCleanup]::ProbeDelete($path) -in @(5,32,33)){
        $pending.Add($path)
    }
}
$busyFolders=@($folders | Where-Object {[UmvShellCleanup]::ProbeDelete($_) -in @(32,33)})
function Remove-Pending {
    for($i=$pending.Count-1; $i -ge 0; $i--){
        try {
            if($PortableRoot){
                if(![IO.File]::Exists($pending[$i])){$pending.RemoveAt($i);continue}
                if([IO.File]::Exists((Join-Path $root 'umv.exe'))){throw 'Portable player was restored during cleanup'}
                $relative=$pending[$i].Substring($root.Length+1).Replace('\','/')
                if((Get-FileHash -LiteralPath $pending[$i] -ErrorAction Stop).Hash -ne $LockedFiles[$relative]){
                    $pending.RemoveAt($i);continue
                }
            }
            if(!$PortableRoot -and [IO.File]::Exists($pending[$i])){
                $attrs=[IO.File]::GetAttributes($pending[$i])
                if(($attrs -band [IO.FileAttributes]::ReadOnly) -and !($attrs -band [IO.FileAttributes]::ReparsePoint)){
                    [IO.File]::SetAttributes($pending[$i],($attrs -band (-bnot [IO.FileAttributes]::ReadOnly)))
                }
            }
            [IO.File]::Delete($pending[$i])
        }catch [IO.IOException] {continue} catch [UnauthorizedAccessException] {continue}
        if(![IO.File]::Exists($pending[$i])){$pending.RemoveAt($i)}
    }
    for($i=0; $i -lt $runtimeDirs.Count;){
        try {[IO.Directory]::Delete($runtimeDirs[$i],$false)}
        catch [IO.DirectoryNotFoundException] {}
        catch [IO.IOException] {$i++;continue}
        catch [UnauthorizedAccessException] {$i++;continue}
        $runtimeDirs.RemoveAt($i)
    }
}
function Stop-Owners([bool]$stopExplorer) {
    foreach($p in @(Get-Process -Name explorer,dllhost -ErrorAction SilentlyContinue)){
        try {
            if($p.SessionId -ne $session){continue}
            if($p.Path -eq $explorer){
                if(!$stopExplorer){continue}
            }else{
                if($p.Path -notin $surrogates){continue}
                $matchesFile=$false
                foreach($module in $p.Modules){if($module.FileName -in $pending){$matchesFile=$true;break}}
                if(!$matchesFile){continue}
            }
            $p.Kill()
            if(!$p.WaitForExit(5000)){throw "Shell process did not exit: $($p.Id)"}
        } catch [InvalidOperationException] {
            if(!$p.HasExited){throw}
        } catch [ComponentModel.Win32Exception] {
            if($p.ProcessName -eq 'explorer' -and !$p.HasExited){throw}
        } finally {$p.Dispose()}
    }
}

Remove-Pending
if(!$pending.Count -and !$busyFolders.Count -and !$runtimeDirs.Count){return}
$restoreDesktop=[UmvShellCleanup]::GetShellWindow() -ne [IntPtr]::Zero
$cleaned=$false
try {
    $deadline=[DateTime]::UtcNow.AddSeconds(12)
    $stopExplorer=$true
    while(($pending.Count -or $busyFolders.Count -or $runtimeDirs.Count) -and [DateTime]::UtcNow -lt $deadline){
        Stop-Owners $stopExplorer
        $stopExplorer=$false
        Remove-Pending
        $busyFolders=@($busyFolders | Where-Object {[UmvShellCleanup]::ProbeDelete($_) -in @(32,33)})
        if($pending.Count -or $busyFolders.Count -or $runtimeDirs.Count){Start-Sleep -Milliseconds 200}
    }
    if($pending.Count -or $busyFolders.Count -or $runtimeDirs.Count){throw ("仍有文件或目录被占用："+(@($pending.ToArray())+$busyFolders+@($runtimeDirs.ToArray()) -join '、'))}
    $cleaned=$true
} finally {
    if($restoreDesktop -and !($cleaned -and $DeferDesktopRestart) -and [UmvShellCleanup]::GetShellWindow() -eq [IntPtr]::Zero){
        Start-Process -FilePath $explorer -WorkingDirectory $env:SystemRoot -WindowStyle Hidden
        $deadline=[DateTime]::UtcNow.AddSeconds(15)
        while([UmvShellCleanup]::GetShellWindow() -eq [IntPtr]::Zero -and [DateTime]::UtcNow -lt $deadline){Start-Sleep -Milliseconds 200}
        if([UmvShellCleanup]::GetShellWindow() -eq [IntPtr]::Zero){throw 'Windows 桌面未能重新启动'}
    }
}
# Inno owns desktop restoration after it finishes removing this installation.
if($DeferDesktopRestart -and $restoreDesktop){exit 10}
