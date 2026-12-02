[Code]
procedure UninstallStepScript(const Script, Args: String);
var
  Command, Params, Details: String;
  Code: Integer;
  Lines: TExecOutput;
begin
  Command := ExpandConstant('{sysnative}\WindowsPowerShell\v1.0\powershell.exe');
  Params := '-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' +
    ExpandConstant('{app}\portable_config\windows\') + Script + '" ' + Args;
  repeat
    if not ExecAndCaptureOutput(Command, Params, ExpandConstant('{tmp}'), SW_HIDE,
      ewWaitUntilTerminated, Code, Lines) then
      Details := SysErrorMessage(Code)
    else if Code = 0 then
      Exit
    else if GetArrayLength(Lines.StdErr) > 0 then
      Details := Lines.StdErr[0]
    else
      Details := '退出码 ' + IntToStr(Code);
    Log(Script + ': ' + Details);
    if SuppressibleMsgBox('卸载步骤未完成：' + Script + #13#10 + Details,
      mbError, MB_RETRYCANCEL, IDCANCEL) <> IDRETRY then
      RaiseException('卸载中止：' + Details);
  until False;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep <> usUninstall then Exit;
  UninstallStepScript('install-association-guard.ps1', '-DisableAllUsers');
  UninstallStepScript('uninstall-runtime.ps1', '');
  UninstallStepScript('install-media-source.ps1', '-Restore');
  UninstallStepScript('install-shell.ps1', '-Restore');
  UninstallProgressForm.StatusLabel.Caption := '正在释放资源管理器占用的文件…';
  UninstallStepScript('uninstall-explorer.ps1', '-ManifestHash {#GetSHA256OfFile(Stage + "\RELEASE-MANIFEST.json")}');
end;
