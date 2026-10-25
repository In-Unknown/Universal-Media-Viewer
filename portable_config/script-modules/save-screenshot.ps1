param([string]$Source,[string]$SuggestedName,[int]$OwnerPid)
$ErrorActionPreference='Stop'
[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)
$result=@{status='cancelled'}
$dialog=$null
$watch=$null
try {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -ReferencedAssemblies System.Windows.Forms -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Forms;
public class ScreenshotOwner : IWin32Window {
    public IntPtr Handle { get; private set; }
    private delegate bool EnumProc(IntPtr h,IntPtr p);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumProc f,IntPtr p);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr h,out uint p);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] private static extern int GetClassName(IntPtr h,StringBuilder s,int n);
    public ScreenshotOwner(int pid) {
        EnumWindows((h,p)=>{uint id;GetWindowThreadProcessId(h,out id);
            var s=new StringBuilder(256);GetClassName(h,s,256);
            if(id==pid && s.ToString().Equals("mpv",StringComparison.OrdinalIgnoreCase)){Handle=h;return false;}return true;
        },IntPtr.Zero);
    }
}
'@
    [Windows.Forms.Application]::EnableVisualStyles()
    $dialog=[Windows.Forms.SaveFileDialog]::new()
    $dialog.AutoUpgradeEnabled=$true
    $dialog.Title=[string]::Concat([char[]]@(0x4fdd,0x5b58,0x622a,0x56fe))
    $dialog.Filter='PNG (*.png)|*.png'
    $dialog.DefaultExt='png'
    $dialog.AddExtension=$true
    $dialog.OverwritePrompt=$true
    $dialog.RestoreDirectory=$true
    $dialog.FileName=$SuggestedName
    $watch=[Windows.Forms.Timer]::new()
    $watch.Interval=500
    $watch.add_Tick({ if(-not (Get-Process -Id $OwnerPid -ErrorAction SilentlyContinue)){[Environment]::Exit(0)} })
    $watch.Start()
    $owner=[ScreenshotOwner]::new($OwnerPid)
    if($dialog.ShowDialog($owner) -eq [Windows.Forms.DialogResult]::OK) {
        # Overwrite consent is obtained by the native dialog before copying.
        [IO.File]::Copy($Source,$dialog.FileName,$true)
        $result=@{status='saved';path=$dialog.FileName}
    }
} catch { $result=@{status='error';message=$_.Exception.Message} }
finally {
    if($watch){$watch.Stop();$watch.Dispose()}
    if($dialog){$dialog.Dispose()}
    if($Source -and [IO.File]::Exists($Source)){[IO.File]::Delete($Source)}
}
$result | ConvertTo-Json -Compress
