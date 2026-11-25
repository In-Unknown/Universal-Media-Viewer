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
AppName=mpv Viewer
AppVersion={#Version}
AppPublisher=mpv Viewer
AppPublisherURL=https://github.com/In-Unknown/mpv-viewer
DefaultDirName={localappdata}\Programs\mpv Viewer
DefaultGroupName=mpv Viewer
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
UninstallDisplayIcon={app}\mpv.exe

[Languages]
Name: "chinesesimp"; MessagesFile: "languages\ChineseSimplified.isl"

[Files]
Source: "{#Stage}\*"; DestDir: "{app}"; Flags: recursesubdirs createallsubdirs ignoreversion

[Icons]
Name: "{autoprograms}\mpv Viewer"; Filename: "{app}\mpv.exe"

[UninstallRun]
Filename: "{sys}\WindowsPowerShell\v1.0\powershell.exe"; Parameters: "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File ""{app}\portable_config\windows\install-media-source.ps1"" -Restore"; Flags: runhidden waituntilterminated
Filename: "{sys}\WindowsPowerShell\v1.0\powershell.exe"; Parameters: "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File ""{app}\portable_config\windows\install-shell.ps1"" -Restore"; Flags: runhidden waituntilterminated

[Code]
procedure CurStepChanged(CurStep: TSetupStep);
var
  ResultCode: Integer;
  Shell: String;
  Parameters: String;
begin
  if CurStep <> ssPostInstall then
    Exit;
  WizardForm.StatusLabel.Caption := '正在注册文件关联和缩略图…';
  Shell := ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe');
  Parameters := '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' +
    ExpandConstant('{app}\portable_config\windows\install-shell.ps1') + '"';
  if not Exec(Shell, Parameters, '', SW_HIDE, ewWaitUntilTerminated, ResultCode) then
    RaiseException('无法启动 Windows 集成注册程序。');
  if ResultCode <> 0 then
    RaiseException('Windows 集成注册失败，退出码：' + IntToStr(ResultCode));
end;
