#ifndef AppVersion
  #error AppVersion must be passed by tool/WindowsBuild.ps1
#endif
#ifndef AppBuild
  #error AppBuild must be passed by tool/WindowsBuild.ps1
#endif

[Setup]
AppId=dev.echoapp.echo
AppName=Echo
AppVersion={#SetupVersion}
AppVerName=Echo {#AppVersion} (Build {#AppBuild})
AppPublisher=Echo
DefaultDirName={localappdata}\Programs\Echo
DefaultGroupName=Echo
DisableDirPage=no
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
OutputDir=..\build\dist
OutputBaseFilename=Echo-{#AppVersion}+{#AppBuild}-Windows-x64-Setup
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\echo.exe
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes
RestartApplications=no
Uninstallable=yes
VersionInfoVersion={#SetupVersion}
VersionInfoProductName=Echo
VersionInfoProductVersion={#SetupVersion}
VersionInfoCompany=Echo

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Additional shortcuts:"; Flags: unchecked

[Icons]
Name: "{group}\Echo"; Filename: "{app}\echo.exe"; WorkingDir: "{app}"
Name: "{autodesktop}\Echo"; Filename: "{app}\echo.exe"; WorkingDir: "{app}"; Tasks: desktopicon
Name: "{group}\Uninstall Echo"; Filename: "{uninstallexe}"; WorkingDir: "{app}"
