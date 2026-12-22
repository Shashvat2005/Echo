[Setup]
AppId=dev.echoapp.echo
AppName=Echo
AppVersion=0.2.1
DefaultDirName={localappdata}\Programs\Echo
DefaultGroupName=Echo
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
OutputDir=..\build\dist
OutputBaseFilename=Echo-0.2.1-x64
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\echo.exe
Compression=lzma2
SolidCompression=yes
[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: recursesubdirs createallsubdirs
[Icons]
Name: "{group}\Echo"; Filename: "{app}\echo.exe"
