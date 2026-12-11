[Files]
; Setup owns the two external binaries, including rollback and uninstall.
Source: "{#Stage}\portable_config\windows\ensure-media-tools.ps1"; Flags: dontcopy
Source: "{#Stage}\portable_config\windows\media-download.ps1"; Flags: dontcopy
Source: "{#Stage}\portable_config\windows\media-tools.json"; Flags: dontcopy
Source: "{tmp}\verified-media\bin\ffmpeg.exe"; DestDir: "{app}\portable_config\windows\ffmpeg\bin"; ExternalSize: {#FFmpegSize}; Flags: external ignoreversion
Source: "{tmp}\verified-media\bin\ffprobe.exe"; DestDir: "{app}\portable_config\windows\ffmpeg\bin"; ExternalSize: {#FFprobeSize}; Flags: external ignoreversion

[Code]
var
  MediaPage: TOutputProgressWizardPage;
  MediaDetails: TNewMemo;
  MediaCancel: TNewButton;
  MediaPhase, MediaReason: String;
  LastProgressLog: Integer;

procedure StopMediaDownload(Sender: TObject);
begin
  if SaveStringToFile(ExpandConstant('{tmp}\media-cancel'), '1', False) then begin
    MediaCancel.Enabled := False;
    MediaPage.SetText('正在取消…', '等待当前网络请求结束');
  end;
end;

procedure InitializeWizard;
begin
  MediaPage := CreateOutputProgressPage('准备媒体分析组件', '校验完成后继续安装 UMV。');
  MediaDetails := TNewMemo.Create(WizardForm);
  MediaDetails.Parent := MediaPage.Surface;
  MediaDetails.Top := MediaPage.ProgressBar.Top + MediaPage.ProgressBar.Height + ScaleY(8);
  MediaDetails.Width := MediaPage.SurfaceWidth;
  MediaDetails.ReadOnly := True;
  MediaDetails.ScrollBars := ssVertical;
  MediaDetails.WordWrap := True;
  MediaCancel := TNewButton.Create(WizardForm);
  MediaCancel.Parent := MediaPage.Surface;
  MediaCancel.Caption := '取消下载';
  MediaCancel.Width := ScaleX(85);
  MediaCancel.Height := WizardForm.CancelButton.Height;
  MediaCancel.Left := MediaPage.SurfaceWidth - MediaCancel.Width;
  MediaCancel.Top := MediaPage.SurfaceHeight - MediaCancel.Height;
  MediaCancel.OnClick := @StopMediaDownload;
  MediaDetails.Height := MediaCancel.Top - MediaDetails.Top - ScaleY(6);
end;

procedure MediaOutput(const S: String; const Error, FirstLine: Boolean);
var
  Value, Kind: String;
  Delimiter, Progress: Integer;
begin
  Kind := Copy(S, 1, 2);
  Value := Copy(S, 3, Length(S));
  if Kind = 'P|' then begin
    Delimiter := Pos('|', Value);
    if Delimiter > 0 then begin
      Progress := StrToIntDef(Copy(Value, 1, Delimiter-1), 0);
      MediaPage.SetText(MediaPhase, Copy(Value, Delimiter+1, Length(Value)));
      MediaPage.SetProgress(Progress, 1000);
      if (Progress = 1000) or (Progress div 100 <> LastProgressLog) then begin
        LastProgressLog := Progress div 100;
        Log('[FFmpeg] ' + Copy(Value, Delimiter+1, Length(Value)));
      end;
    end;
    Exit;
  end;
  if Kind = 'S|' then begin
    MediaPhase := Value;
    MediaPage.SetText(MediaPhase, '');
  end else if Kind = 'E|' then
    MediaReason := Value
  else if Kind <> 'I|' then begin
    Value := S;
    if Error then MediaReason := S;
  end;
  if Value <> '' then begin
    Log('[FFmpeg] ' + Value);
    MediaDetails.Lines.Add(Value);
    MediaDetails.SelStart := Length(MediaDetails.Text);
  end;
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  TempDir, Args, ReuseDir: String;
  Code: Integer;
begin
  Result := '';
  MediaReason := '';
  LastProgressLog := -1;
  TempDir := ExpandConstant('{tmp}');
  MediaPhase := '正在检查 FFmpeg 和 ffprobe…';
  MediaPage.SetText(MediaPhase, '');
  MediaPage.SetProgress(0, 1000);
  MediaDetails.Clear;
  MediaCancel.Enabled := True;
  DeleteFile(TempDir + '\media-cancel');
  if not WizardSilent then MediaPage.Show;
  try
    try
      ExtractTemporaryFile('ensure-media-tools.ps1');
      ExtractTemporaryFile('media-tools.json');
      ExtractTemporaryFile('media-download.ps1');
      ReuseDir := ExpandConstant('{param:UMVREUSEMEDIA|}');
      if ReuseDir = '' then ReuseDir := ExpandConstant('{app}\portable_config\windows\ffmpeg');
      Args := '-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' +
        TempDir + '\ensure-media-tools.ps1" -SetupOutput -InstallDirectory "' + TempDir +
        '\verified-media" -ReuseDirectory "' + ReuseDir +
        '" -CancelFile "' + TempDir + '\media-cancel"';
      if not ExecAndLogOutput(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'),
        Args, TempDir, SW_HIDE, ewWaitUntilTerminated, Code, @MediaOutput) then
        Result := '启动组件安装程序失败：' + SysErrorMessage(Code)
      else if Code <> 0 then
        Result := '媒体组件准备失败（退出码 ' + IntToStr(Code) + '）：' + MediaReason;
      if FileExists(TempDir + '\media-cancel') then
        Result := '已取消准备媒体组件。';
    except
      Result := GetExceptionMessage;
    end;
    if Result <> '' then begin
      Log(Result);
      Result := Result + #13#10 + '解决问题后可以重试。安装日志：' + ExpandConstant('{log}');
    end;
  finally
    MediaPage.Hide;
  end;
end;
