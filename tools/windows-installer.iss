[Setup]
AppId={{54524869-7B69-414F-BCA2-7CF3C0144CB8}
AppName=IMU Manager
AppVersion={#ImuVersion}
DefaultDirName={autopf}\IMU Manager
DefaultGroupName=IMU Manager
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog commandline
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
SetupIconFile=..\app\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\imu_manager.exe
OutputDir=..
OutputBaseFilename=imu-manager-windows-x64-setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern

[Languages]
Name: "italian"; MessagesFile: "compiler:Languages\Italian.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Files]
Source: "..\app\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\IMU Manager"; Filename: "{app}\imu_manager.exe"
