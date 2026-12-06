param([ValidateSet('Acquire','Release','Bootstrap')] [string]$Mode='Acquire',
      [ValidatePattern('^S-1-[0-9-]+$')] [string]$OwnerSid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value)
$ErrorActionPreference='Stop'
$player=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\umv.exe'))
$statePath='SOFTWARE\Universal Media Viewer\ExplorerAlert'
$hive=[Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine','Registry64')
$taskName='UMV Explorer association notifications'

# Query local volume metadata without following filesystem links as SYSTEM.
# A dismounted volume, inaccessible path or remote mapping is indeterminate.
$localProbe=@'
using System;
using System.Text;
using System.Runtime.InteropServices;
public static class UmvLocalPlayer {
    [DllImport("kernel32", CharSet=CharSet.Unicode)]
    static extern uint QueryDosDevice(string drive, StringBuilder target, int capacity);
    [StructLayout(LayoutKind.Sequential)]
    struct UnicodeString { public ushort Length, Capacity; public IntPtr Buffer; }
    [StructLayout(LayoutKind.Sequential)]
    struct ObjectAttributes {
        public int Size; public IntPtr Root, Name; public uint Flags; public IntPtr Security, Quality;
    }
    [DllImport("ntdll")]
    static extern uint NtQueryAttributesFile(ref ObjectAttributes obj, IntPtr output);
    public static int Presence(string path) {
        if (path.Length < 4 || path[1] != ':' || path[2] != '\\') return 0;
        var device = new StringBuilder(1024);
        if (QueryDosDevice(path.Substring(0, 2), device, device.Capacity) == 0 ||
            !System.Text.RegularExpressions.Regex.IsMatch(device.ToString(), @"^\\Device\\HarddiskVolume[0-9]+$"))
            return 0;
        string full = device + path.Substring(2);
        if (full.Length >= 32767) return 0;
        var name = new UnicodeString { Length=(ushort)(2*full.Length), Capacity=(ushort)(2*full.Length+2) };
        var obj = new ObjectAttributes { Size=Marshal.SizeOf(typeof(ObjectAttributes)), Flags=0x1040 };
        name.Buffer=Marshal.StringToHGlobalUni(full);
        obj.Name=Marshal.AllocHGlobal(Marshal.SizeOf(typeof(UnicodeString)));
        var output=Marshal.AllocHGlobal(40);
        try {
            Marshal.StructureToPtr(name,obj.Name,false);
            uint status=NtQueryAttributesFile(ref obj,output);
            if (status==0) return 1;
            return status==0xc0000034 || status==0xc000003a ? -1 : 0;
        } finally {
            Marshal.FreeHGlobal(output); Marshal.FreeHGlobal(obj.Name); Marshal.FreeHGlobal(name.Buffer);
        }
    }
}
'@

# The scheduler stores this fixed action in its administrator-owned definition.
# It loads no script or executable from a portable installation.
$maintain={
    param([string]$operation='Sweep',[string]$player)
    $ErrorActionPreference='Stop'
    $machine=[Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine','Registry64')
    $statePath='SOFTWARE\Universal Media Viewer\ExplorerAlert'
    $policyPath='SOFTWARE\Policies\Microsoft\Windows\Explorer'
    $taskName='UMV Explorer association notifications'
    $name='NoNewAppAlert'
    $state=$machine.OpenSubKey($statePath,$true)
    if (!$state -and $operation -ne 'Acquire') {return}
    if (!$state) {$state=$machine.CreateSubKey($statePath)}
    $policy=$machine.CreateSubKey($policyPath)
    try {
        if (!$state.GetValue('Captured',0)) {
            if ($policy.GetValueNames() -contains $name) {
                $state.SetValue('Original',$policy.GetValue($name,$null,'DoNotExpandEnvironmentNames'),$policy.GetValueKind($name))
            }
            $state.SetValue('Captured',1,'DWord')
        }
        $owners=@($state.GetValue('Players',[string[]]@()) | Where-Object {$_})
        if ($operation -eq 'Acquire' -and $player -notin $owners) {
            $owners+= $player
            $state.SetValue('Witness:'+$player,$OwnerSid+'|'+[guid]::NewGuid().ToString('N'))
        }
        if ($operation -eq 'Release') {
            $owners=@($owners | Where-Object {$_ -ne $player})
            $state.DeleteValue('Witness:'+$player,$false)
        }
        if ($operation -eq 'Sweep') {
            $owners=@(foreach ($file in $owners) {
                $presence=[UmvLocalPlayer]::Presence($file)
                $identity=[string]$state.GetValue('Witness:'+$file)
                $report=$null
                if ($identity -match '^(S-1-[0-9-]+)\|([a-f0-9]{32})$') {
                    $token=$matches[2]
                    $report=[Microsoft.Win32.Registry]::Users.OpenSubKey(($matches[1]+'\Software\UMV\RemovedPortableCopies'))
                }
                try {
                    # A user-context check can confirm deletion on a network
                    # share or linked path without giving SYSTEM network access.
                    if ($presence -eq 0 -and $report -and $report.GetValue($token) -eq 1) {$presence=-1}
                    if ($presence -lt 0) {
                        $state.DeleteValue('Witness:'+$file,$false)
                    } else {$file}
                } finally {if($report){$report.Dispose()}}
            })
        }
        $state.SetValue('Players',[string[]]$owners,'MultiString')
        if ($owners.Count) {
            if ($policy.GetValue($name) -ne 1 -or $policy.GetValueKind($name) -ne 'DWord') {
                $policy.SetValue($name,1,'DWord')
            }
            return
        }
        if ($state.GetValueNames() -contains 'Original') {
            $policy.SetValue($name,$state.GetValue('Original',$null,'DoNotExpandEnvironmentNames'),$state.GetValueKind('Original'))
        } else {$policy.DeleteValue($name,$false)}
        $service=New-Object -ComObject Schedule.Service
        $service.Connect()
        try {$service.GetFolder('\').DeleteTask($taskName,0)}
        catch {if ($_.Exception.HResult -ne -2147024894){throw}}
        $state.Dispose()
        $machine.DeleteSubKey($statePath,$false)
        $parent=$machine.OpenSubKey('SOFTWARE\Universal Media Viewer')
        if ($parent) {
            $empty=$parent.SubKeyCount -eq 0 -and $parent.ValueCount -eq 0
            $parent.Dispose()
            if ($empty) {$machine.DeleteSubKey('SOFTWARE\Universal Media Viewer',$false)}
        }
    } finally {$policy.Dispose();$state.Dispose();$machine.Dispose()}
}
$locked={
    param($body,$operation,$owner)
    $mutex=[Threading.Mutex]::new($false,'Global\UMV-ExplorerAlert-v1')
    $held=$false
    try {
        try {$held=$mutex.WaitOne(30000)} catch [Threading.AbandonedMutexException] {$held=$true}
        if (!$held) {throw 'Timed out waiting for UMV association policy'}
        & $body $operation $owner
    } finally {if ($held) {$mutex.ReleaseMutex()};$mutex.Dispose()}
}
if ($Mode -eq 'Bootstrap') {
    if (!(Test-Path -LiteralPath $player -PathType Leaf)) {return}
    $state=$hive.OpenSubKey($statePath)
    if ($state) {
        try {if ($player -in @($state.GetValue('Players'))) {return}} finally {$state.Dispose()}
    }
    $principal=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    if (!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        $shell=Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
        # Serialize concurrent first launches, and remember a UAC cancellation.
        $cache=[IO.Directory]::CreateDirectory((Join-Path $PSScriptRoot '../cache/associations'))
        $marker=Join-Path $cache.FullName ('explorer-alert-'+$principal.Identity.User.Value+'.flag')
        try {$attempt=[IO.File]::Open($marker,'OpenOrCreate','ReadWrite','None')}
        catch [IO.IOException] {return}
        try {
            if ($attempt.Length) {return}
            try {
                $result=Start-Process $shell -Verb RunAs -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "'+$PSCommandPath+'" -Mode Acquire -OwnerSid '+$OwnerSid) -Wait -PassThru
            } catch {
                $cause=$_.Exception.GetBaseException()
                if ($cause.NativeErrorCode -eq 1223) {$attempt.WriteByte(1);return}
                throw
            }
            if ($result.ExitCode -ne 0) {throw 'Windows did not enable the UMV Explorer policy'}
        } finally {$attempt.Dispose()}
        return
    }
    $Mode='Acquire'
}
if ($Mode -eq 'Acquire' -and !(Test-Path -LiteralPath $player -PathType Leaf)) {throw 'UMV executable is missing'}
# Combine registration and state changes under the same lock so a concurrent
# uninstall cannot delete the just-created task or lose the original policy.
& $locked {
    param($operation,$owner)
    if ($operation -eq 'Acquire') {
        $service=New-Object -ComObject Schedule.Service
        $service.Connect()
        $task=$service.NewTask(0)
        $task.RegistrationInfo.Description='UMV restores the original Explorer new-app notification setting after the last local player is removed.'
        $task.Principal.UserId='S-1-5-18'
        $task.Principal.LogonType=5
        $task.Settings.DisallowStartIfOnBatteries=$false
        $task.Settings.StopIfGoingOnBatteries=$false
        $task.Settings.StartWhenAvailable=$true
        $task.Settings.ExecutionTimeLimit='PT1M'
        $daily=$task.Triggers.Create(2)
        $daily.StartBoundary=[DateTime]::Now.AddMinutes(1).ToString('yyyy-MM-ddTHH:mm:ss')
        $daily.DaysInterval=1
        $daily.Repetition.Interval='PT5M'
        $daily.Repetition.Duration='P1D'
        $action=$task.Actions.Create(0)
        $action.Path=Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
        $action.WorkingDirectory=[Environment]::SystemDirectory
        $script="Add-Type -TypeDefinition @'`n"+$localProbe+"`n'@`n& {"+$locked.ToString()+'} {'+$maintain.ToString()+'} Sweep'
        $action.Arguments='-NoLogo -NoProfile -NonInteractive -EncodedCommand '+[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($script))
        $acl='D:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;GRGX;;;AU)'
        [void]$service.GetFolder('\').RegisterTaskDefinition($taskName,$task,6,'S-1-5-18',$null,5,$acl)
    }
    & $maintain $operation $owner
} $Mode $player
if ([Environment]::UserInteractive -and !('UMV.UmvPolicyBroadcast' -as [type])) {
    Add-Type -Name UmvPolicyBroadcast -Namespace UMV -MemberDefinition @'
        [System.Runtime.InteropServices.DllImport("user32.dll", CharSet=System.Runtime.InteropServices.CharSet.Unicode)]
        public static extern System.IntPtr SendMessageTimeout(System.IntPtr hwnd, uint msg, System.UIntPtr wParam, string setting, uint flags, uint timeout, out System.UIntPtr result);
'@
}
if ('UMV.UmvPolicyBroadcast' -as [type]) {
    $reply=[UIntPtr]::Zero
    [void][UMV.UmvPolicyBroadcast]::SendMessageTimeout([IntPtr]0xffff,0x1a,[UIntPtr]::Zero,'Policy',2,500,[ref]$reply)
}
