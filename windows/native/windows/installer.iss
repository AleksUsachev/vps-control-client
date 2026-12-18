#ifndef AppSource
  #error AppSource is required
#endif
#ifndef OutputFolder
  #error OutputFolder is required
#endif
[Setup]
AppId={{667BBBC5-3C77-4F4C-9669-E2E3A725B603}
AppName=VPS Control Client
AppVersion=1.0.14
DefaultDirName={autopf}\VPS Control Client
DisableDirPage=yes
DefaultGroupName=VPS Control Client
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=admin
AppMutex=Global\VCCDesktopLauncher1,Global\VCCDesktopRunner1
UninstallDisplayIcon={app}\VPS-Control-Client.exe
OutputDir={#OutputFolder}
OutputBaseFilename=VPS-Control-Client-1.0.14-Windows-x64-Setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
[Files]
Source: "{#AppSource}\*"; DestDir: "{app}"; Flags: recursesubdirs createallsubdirs ignoreversion
[Icons]
Name: "{group}\VPS Control Client"; Filename: "{app}\VPS-Control-Client.exe"
Name: "{group}\VPS Control Client - Recovery"; Filename: "{app}\VPS-Control-Client.exe"; Parameters: "--recover-only"
Name: "{autodesktop}\VPS Control Client"; Filename: "{app}\VPS-Control-Client.exe"
[Code]
function InitializeUninstall(): Boolean;
var ResultCode: Integer;
begin
  Result := Exec(ExpandConstant('{app}\VPS-Control-Client.exe'), '--recover-only', '', SW_HIDE, ewWaitUntilTerminated, ResultCode) and (ResultCode = 0);
  if Result then begin
    Result := Exec(ExpandConstant('{app}\VPS-Control-Client.exe'), '--autostart-uninstall', '', SW_HIDE, ewWaitUntilTerminated, ResultCode) and (ResultCode = 0);
    if not Result then MsgBox('VPS Control Client startup task cleanup could not be confirmed. Retry uninstall.', mbError, MB_OK);
    exit;
  end;
  if not Result then MsgBox('VPN cleanup could not be confirmed. Close VPS Control Client and retry Recovery before uninstalling.', mbError, MB_OK);
end;
