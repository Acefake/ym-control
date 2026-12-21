#ifndef MyAppVersion
  #define MyAppVersion "0.1.1"
#endif

#ifndef SourceDir
  #define SourceDir "..\..\dist\ym-control-v0.1.1-windows-x64"
#endif

[Setup]
AppId={{8E6B5A4C-3F91-4B7E-9A2D-1C4E7F8A9B01}}
AppName=YM Control
AppVersion={#MyAppVersion}
AppPublisher=ym-control
AppPublisherURL=https://github.com/Acefake/ym-control
AppSupportURL=https://github.com/Acefake/ym-control/issues
AppUpdatesURL=https://github.com/Acefake/ym-control/releases
DefaultDirName={autopf}\YM Control
DefaultGroupName=YM Control
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
OutputBaseFilename=ym-control-v{#MyAppVersion}-windows-x64-setup
SetupIconFile=..\..\apps\ym_client\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\ym_client.exe
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
CloseApplications=force
RestartApplications=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\YM Control"; Filename: "{app}\ym_client.exe"
Name: "{group}\Uninstall YM Control"; Filename: "{uninstallexe}"
Name: "{autodesktop}\YM Control"; Filename: "{app}\ym_client.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\ym_client.exe"; Description: "{cm:LaunchProgram,YM Control}"; Flags: nowait postinstall skipifsilent
