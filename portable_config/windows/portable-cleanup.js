// Task Scheduler starts this GUI host in the signed-in user's session. Run
// sets the child's initial window state before PowerShell can create a console.
var files = new ActiveXObject("Scripting.FileSystemObject");
var shell = new ActiveXObject("WScript.Shell");
var env = shell.Environment("Process");
env.Item("UMV_CLEANUP_FILE") = files.BuildPath(
    files.GetParentFolderName(WScript.ScriptFullName), "portable-cleanup.ps1");
var powershell = files.BuildPath(files.GetSpecialFolder(1), "WindowsPowerShell\\v1.0\\powershell.exe");
var command = '"' + powershell + '" -NoLogo -NoProfile -NonInteractive -WindowStyle Hidden' +
    ' -ExecutionPolicy Bypass -File "%UMV_CLEANUP_FILE%" -Mode Collect';
WScript.Quit(shell.Run(command, 0, true));
