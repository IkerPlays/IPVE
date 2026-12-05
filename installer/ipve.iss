; Instalador por usuario (no requiere administrador) de IPVE.
; Compilar con: ISCC /DAppVersion=1.0.0 /DOutName=IPVE_setup installer/ipve.iss
#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef OutName
  #define OutName "IPVE_setup"
#endif

[Setup]
AppId={{B8E3F3B2-6A57-4C0E-9E55-1D6F2A1C7A10}
AppName=IPVE
AppVerName=IPVE {#AppVersion}
AppVersion={#AppVersion}
AppPublisher=IkerPlays
DefaultDirName={localappdata}\Programs\IPVE
DefaultGroupName=IPVE
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
OutputDir=Output
OutputBaseFilename={#OutName}
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\ipve.exe
Compression=lzma2/fast
SolidCompression=no
DisableWelcomePage=yes
DisableDirPage=auto
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "spanish"; MessagesFile: "compiler:Languages\Spanish.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: recursesubdirs createallsubdirs ignoreversion

[Icons]
Name: "{autoprograms}\IPVE"; Filename: "{app}\ipve.exe"
Name: "{autodesktop}\IPVE"; Filename: "{app}\ipve.exe"; Tasks: desktopicon

[Run]
; Sin skipifsilent: tras una actualización silenciosa la app se vuelve a abrir.
Filename: "{app}\ipve.exe"; Description: "Abrir IPVE"; Flags: nowait postinstall
