#ifndef Stage
  #error Stage must point to the verified runtime directory
#endif
#ifndef Version
  #error Version is required
#endif
#ifndef OutputDir
  #error OutputDir is required
#endif
#ifndef InstallerBase
  #error InstallerBase is required
#endif

[Setup]
AppId={{54E48A37-9130-4F7B-9471-6541A2B793E8}
AppName=通用媒体视听器
AppVersion={#Version}
AppPublisher=UMV
AppPublisherURL=https://github.com/In-Unknown/mpv-viewer
DefaultDirName={localappdata}\Programs\UMV
DefaultGroupName=通用媒体视听器
DisableDirPage=no
WizardStyle=modern
ShowLanguageDialog=no
PrivilegesRequired=admin
ArchitecturesAllowed=x64
ArchitecturesInstallIn64BitMode=x64
OutputDir={#OutputDir}
OutputBaseFilename={#InstallerBase}
Compression=lzma2/max
SolidCompression=yes
ChangesAssociations=yes
CloseApplications=force
RestartApplications=yes
UninstallDisplayIcon={app}\umv.exe
SetupLogging=yes
SetupIconFile={#Stage}\portable_config\icons\app.ico

[Languages]
Name: "chinesesimp"; MessagesFile: "languages\ChineseSimplified.isl"

[Files]
Source: "{#Stage}\*"; DestDir: "{app}"; Flags: recursesubdirs createallsubdirs ignoreversion
Source: "installer-register.ps1"; Flags: dontcopy

[Icons]
Name: "{autoprograms}\通用媒体视听器"; Filename: "{app}\umv.exe"; IconFilename: "{app}\portable_config\icons\app.ico"

[Tasks]
Name: "maintainassociations"; Description: "将支持的媒体格式设为默认由通用媒体视听器打开，并在登录后持续维护关联"; GroupDescription: "文件关联："

[UninstallRun]
Filename: "{sys}\WindowsPowerShell\v1.0\powershell.exe"; Parameters: "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File ""{app}\portable_config\windows\install-association-guard.ps1"" -DisableAllUsers"; Flags: runhidden waituntilterminated
Filename: "{sys}\WindowsPowerShell\v1.0\powershell.exe"; Parameters: "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File ""{app}\portable_config\windows\uninstall-runtime.ps1"""; Flags: runhidden waituntilterminated
Filename: "{sys}\WindowsPowerShell\v1.0\powershell.exe"; Parameters: "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File ""{app}\portable_config\windows\install-media-source.ps1"" -Restore"; Flags: runhidden waituntilterminated
Filename: "{sys}\WindowsPowerShell\v1.0\powershell.exe"; Parameters: "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File ""{app}\portable_config\windows\install-shell.ps1"" -Restore"; Flags: runhidden waituntilterminated
Filename: "{sys}\WindowsPowerShell\v1.0\powershell.exe"; Parameters: "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File ""{app}\portable_config\windows\uninstall-explorer.ps1"""; Flags: runhidden waituntilterminated

[UninstallDelete]
Type: filesandordirs; Name: "{app}\portable_config\cache"
Type: filesandordirs; Name: "{app}\portable_config\watch_later"
Type: files; Name: "{app}\portable_config\windows\shell-state.json"
Type: files; Name: "{app}\portable_config\windows\media-source-shell-state.json"
Type: files; Name: "{app}\portable_config\windows\installation-mode.flag"

#include "installer-media.iss"

[Code]
procedure CurStepChanged(CurStep: TSetupStep);
var
  ResultCode: Integer;
  Shell: String;
  Parameters: String;
  LogDir: String;
begin
  if CurStep <> ssPostInstall then
    Exit;
  WizardForm.StatusLabel.Caption := '正在注册文件关联和缩略图…';
  Shell := ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe');
  ExtractTemporaryFile('installer-register.ps1');
  LogDir := ExpandConstant('{app}\portable_config\cache\installer');
  ForceDirectories(LogDir);
  Parameters := '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' +
    ExpandConstant('{tmp}\installer-register.ps1') + '" -Script "' +
    ExpandConstant('{app}\portable_config\windows\install-shell.ps1') + '" -LogDir "' + LogDir + '"';
  if not Exec(Shell, Parameters, '', SW_HIDE, ewWaitUntilTerminated, ResultCode) then
    RaiseException('无法启动 Windows 集成注册程序。');
  if ResultCode <> 0 then
    RaiseException('Windows 集成注册失败，退出码：' + IntToStr(ResultCode) +
      '。详情见安装目录 portable_config\cache\installer\registration-error.log');
  if WizardIsTaskSelected('maintainassociations') then begin
    if not SaveStringToFile(ExpandConstant('{app}\portable_config\windows\installation-mode.flag'), 'enabled', False) then
      RaiseException('无法记录关联维护选项。');
    WizardForm.StatusLabel.Caption := '正在设置并验证默认应用，启动关联维护…';
    Parameters := '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' +
      ExpandConstant('{app}\portable_config\windows\install-association-guard.ps1') + '"';
    if not ExecAsOriginalUser(Shell, Parameters, '', SW_HIDE, ewWaitUntilTerminated, ResultCode) then
      RaiseException('无法以当前登录用户身份启动文件关联维护程序。');
    if ResultCode <> 0 then
      MsgBox('文件关联维护未能完成。请查看安装目录 portable_config\cache\associations\association-status.json；Windows 可能拒绝更改受保护的默认应用，此时请在系统“默认应用”中选择通用媒体视听器。', mbError, MB_OK);
  end else begin
    if not SaveStringToFile(ExpandConstant('{app}\portable_config\windows\installation-mode.flag'), 'disabled', False) then
      RaiseException('无法记录关联维护选项。');
    Parameters := '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' +
      ExpandConstant('{app}\portable_config\windows\install-association-guard.ps1') + '" -Disable';
    if not ExecAsOriginalUser(Shell, Parameters, '', SW_HIDE, ewWaitUntilTerminated, ResultCode) then
      RaiseException('无法停用当前用户的关联维护程序。');
    if ResultCode <> 0 then
      RaiseException('停用关联维护失败，退出码：' + IntToStr(ResultCode));
  end;
end;
