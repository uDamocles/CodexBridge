[Setup]
AppId={{B1A69B90-24CA-4C34-90B8-77FD25DE08A4}
AppName=Codex Bridge
AppVersion={#AppVersion}
DefaultDirName={localappdata}\Programs\CodexBridge
DefaultGroupName=Codex Bridge
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
UninstallDisplayIcon={app}\CodexBridge.exe
LicenseFile={#SourceRoot}\LICENSE
SetupIconFile={#SourceRoot}\frontend\windows\runner\resources\app_icon.ico
OutputDir={#OutputDir}
OutputBaseFilename={#OutputName}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern

[Files]
Source: "{#BundleDir}\*"; DestDir: "{app}"; Excludes: "*.pdb"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\Codex Bridge"; Filename: "{app}\CodexBridge.exe"

[Run]
Filename: "{app}\CodexBridge.exe"; Description: "Open Codex Bridge"; Flags: nowait postinstall skipifsilent
