#ifndef AppVersion
  #define AppVersion "3.2.1"
#endif

[Setup]
AppId={{A7C4F9B2-3D61-4E8A-9C15-7B2E4D8F1A30}
AppName=PC Pulse
AppVersion={#AppVersion}
AppVerName=PC Pulse v{#AppVersion}
AppPublisher=PC Pulse Open Source
AppPublisherURL=https://github.com/ari123rm/pc-pulse
AppSupportURL=https://github.com/ari123rm/pc-pulse/issues
AppUpdatesURL=https://github.com/ari123rm/pc-pulse/releases
DefaultDirName={localappdata}\PCPulse
DefaultGroupName=PC Pulse
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\target\installer
OutputBaseFilename=PCPulse_Setup
SetupIconFile=..\src\assets\pcpulse.ico
UninstallDisplayIcon={app}\PCPulse.exe
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
VersionInfoVersion={#AppVersion}.0
VersionInfoCompany=PC Pulse Open Source
VersionInfoDescription=PC Pulse Setup Installer
VersionInfoProductName=PC Pulse
VersionInfoProductVersion={#AppVersion}.0
VersionInfoCopyright=MIT License - github.com/ari123rm/pc-pulse

[Languages]
Name: "brazilianportuguese"; MessagesFile: "compiler:Languages\BrazilianPortuguese.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "..\target\release\PCPulse.exe"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\PC Pulse"; Filename: "{app}\PCPulse.exe"
Name: "{autodesktop}\PC Pulse"; Filename: "{app}\PCPulse.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\PCPulse.exe"; Description: "{cm:LaunchProgram,PC Pulse}"; Flags: nowait postinstall skipifsilent
