; Inno Setup 6 script for the Windows installer (built by CI; see docs/RELEASE.md).
; Compile:  iscc /DAppVersion=1.0.0 /DSourceDir=build\windows\x64\runner\Release /DOutputDir=out /DOutputName=HajiraKhata-1.0.0-windows-setup windows\installer\hajira_khata.iss
#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\..\build\windows\x64\runner\Release"
#endif
#ifndef OutputDir
  #define OutputDir "..\..\build\installer"
#endif
#ifndef OutputName
  #define OutputName "HajiraKhata-windows-setup"
#endif

[Setup]
; Never change AppId: it is how a newer setup upgrades an older install in place.
AppId={{6F0B7C52-3E4D-4B1A-9C65-2A8D1F7E40B3}
AppName=Hajira Khata
AppVersion={#AppVersion}
AppVerName=Hajira Khata {#AppVersion}
AppPublisher=Hajira Khata
DefaultDirName={autopf}\Hajira Khata
DefaultGroupName=Hajira Khata
DisableProgramGroupPage=yes
UninstallDisplayIcon={app}\attendance_alamin.exe
UninstallDisplayName=Hajira Khata
SetupIconFile=..\runner\resources\app_icon.ico
OutputDir={#OutputDir}
OutputBaseFilename={#OutputName}
; Per-machine (Program Files) by default; the user may pick "just for me" in the dialog.
PrivilegesRequired=admin
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
Compression=lzma2/ultra64
SolidCompression=yes
LZMAUseSeparateProcess=yes
WizardStyle=modern
; Show the welcome page: it says that installing over an older version keeps the data.
DisableWelcomePage=no
; Upgrading in place: Setup closes the running app (Restart Manager) before replacing
; its files; the app is not restarted by Setup (the Finish page offers to launch it).
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Messages]
WelcomeLabel2=This will install [name/ver] on your computer.%n%nInstalling over an older version keeps your data - no need to uninstall first.%n%nIt is recommended that you close all other applications before continuing.
FinishedLabel=Setup has finished installing [name] on your computer.%n%nInstalling over an older version keeps your data - no need to uninstall first. Your data stays in your user folder, and an automatic backup is kept in Documents\Hajira Khata\Backups.

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
; Includes the VC++ runtime DLLs the workflow copies into the Release folder.
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\Hajira Khata"; Filename: "{app}\attendance_alamin.exe"
Name: "{autodesktop}\Hajira Khata"; Filename: "{app}\attendance_alamin.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\attendance_alamin.exe"; Description: "{cm:LaunchProgram,Hajira Khata}"; Flags: nowait postinstall skipifsilent

[Code]
// The app's data (attendance_alamin.sqlite) lives in the user's roaming AppData under
// the exe's CompanyName\ProductName (path_provider): %APPDATA%\com.imrudra\Hajira Khata.
// Installing over an older version never touches it. Uninstalling keeps it unless the
// user says No to "Keep your data?". The automatic backups in Documents\Hajira Khata\Backups
// are never deleted by the uninstaller.

var
  DeleteUserData: Boolean;

function InitializeUninstall(): Boolean;
begin
  Result := True;
  if UninstallSilent then
    Exit;
  // The app holds this mutex while it runs (windows/runner/main.cpp).
  while CheckForMutexes('Local\HajiraKhata.SingleInstance') do
  begin
    if MsgBox('Hajira Khata is open. Please close it, then click OK.', mbInformation, MB_OKCANCEL) <> IDOK then
    begin
      Result := False;
      Exit;
    end;
  end;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  DataDir: String;
begin
  if CurUninstallStep = usUninstall then
  begin
    DeleteUserData := False;
    if not UninstallSilent then
    begin
      if MsgBox('Keep your data (students, attendance, payments)?' + #13#10 + #13#10 +
        'Yes (recommended): your data stays on this computer and comes back when you install Hajira Khata again.' + #13#10 + #13#10 +
        'No: your data on this computer is deleted. Backup files in Documents\Hajira Khata\Backups are kept.',
        mbConfirmation, MB_YESNO or MB_DEFBUTTON1) = IDNO then
      begin
        DeleteUserData := MsgBox('Delete all Hajira Khata data on this computer? This cannot be undone.',
          mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES;
      end;
    end;
  end;
  if (CurUninstallStep = usPostUninstall) and DeleteUserData then
  begin
    DataDir := ExpandConstant('{userappdata}\com.imrudra\Hajira Khata');
    if DirExists(DataDir) then
      DelTree(DataDir, True, True, True);
    // Only removed when empty.
    RemoveDir(ExpandConstant('{userappdata}\com.imrudra'));
  end;
end;
