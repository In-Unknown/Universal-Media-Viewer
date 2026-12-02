param([string]$RuntimeRoot = ([IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))))
$ErrorActionPreference = 'Stop'
$player = Join-Path $RuntimeRoot 'umv.exe'
$library = Join-Path $RuntimeRoot 'portable_config\windows\viewer-taskbar-group-v3.dll'
$cache = Join-Path ([Environment]::GetFolderPath('ApplicationData')) 'Microsoft\Internet Explorer\Quick Launch\User Pinned\ImplicitAppShortcuts'
if (!(Test-Path -LiteralPath $player -PathType Leaf) -or !(Test-Path -LiteralPath $library -PathType Leaf) -or !(Test-Path -LiteralPath $cache -PathType Container)) { return }
$icons = @{ 'mpv.Viewer.Video' = 101; 'mpv.Viewer.Audio' = 102; 'mpv.Viewer.Image' = 103 }
$shell = New-Object -ComObject Shell.Application
$writer = New-Object -ComObject WScript.Shell
if (!('UmvShortcutNotification' -as [type])) {
    Add-Type @'
using System.Runtime.InteropServices;
public static class UmvShortcutNotification {
    [DllImport("shell32.dll", CharSet=CharSet.Unicode)]
    public static extern void SHChangeNotify(uint change, uint flags, string path, System.IntPtr unused);
}
'@
}
Get-ChildItem -LiteralPath $cache -Directory -Force | Where-Object { !($_.Attributes -band [IO.FileAttributes]::ReparsePoint) } | ForEach-Object {
    $folder = $shell.Namespace($_.FullName)
    foreach ($file in (Get-ChildItem -LiteralPath $_.FullName -File -Force -Filter '*.lnk')) {
        if (!$folder -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
        $item = $folder.ParseName($file.Name)
        if (!$item) { continue }
        $id = $item.ExtendedProperty('System.AppUserModel.ID')
        if (!$id -or !$icons.ContainsKey($id)) { continue }
        $shortcut = $writer.CreateShortcut($file.FullName)
        $icon = "$library,-$($icons[$id])"
        if ($shortcut.TargetPath -eq $player -and ($shortcut.IconLocation -replace ',\s*',',') -eq $icon) { continue }
        $shortcut.TargetPath = $player
        $shortcut.Arguments = '--player-operation-mode=pseudo-gui'
        $shortcut.WorkingDirectory = $RuntimeRoot
        $shortcut.IconLocation = $icon
        $shortcut.Save()
        [UmvShortcutNotification]::SHChangeNotify(0x2000,0x5,$file.FullName,[IntPtr]::Zero)
    }
}
