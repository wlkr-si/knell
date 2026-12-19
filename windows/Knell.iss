#if Arch == "x64"
  #define Machine "x64os"
#elif Arch == "arm64"
  #define Machine "arm64"
#else
  #error Unsupported architecture
#endif

[Setup]
AppId=WLKR.SI.Knell
AppName=Knell
AppVersion={#AppVersion}
AppVerName=Knell {#AppVersion}
AppPublisher=WLKR.SI
AppPublisherURL=https://wlkr.si/knell
AppSupportURL=https://github.com/wlkr-si/knell/issues
AppUpdatesURL=https://github.com/wlkr-si/knell/releases
PrivilegesRequired=lowest
ArchitecturesAllowed={#Machine}
ArchitecturesInstallIn64BitMode={#Machine}
MinVersion=10.0.17763
DefaultDirName={localappdata}\Programs\Knell
DisableDirPage=yes
DisableProgramGroupPage=yes
DisableWelcomePage=yes
CloseApplications=yes
RestartApplications=no
AppMutex=Local\WLKR.SI.Knell
UninstallDisplayName=Knell
UninstallDisplayIcon={app}\Knell.exe
OutputDir={#Destination}
OutputBaseFilename=Knell-setup-{#AppVersion}-windows-{#Arch}
SetupIconFile=Knell.ico
WizardStyle=modern
Compression=lzma2/max
SolidCompression=yes
VersionInfoVersion={#AppVersion}.0

[Files]
Source: "{#Executable}"; DestDir: "{app}"; DestName: "Knell.exe"; Flags: ignoreversion
Source: "..\LICENSE"; DestDir: "{app}"; DestName: "LICENSE.txt"; Flags: ignoreversion

[Icons]
Name: "{userprograms}\Knell"; Filename: "{app}\Knell.exe"

[Run]
Filename: "{app}\Knell.exe"; Description: "Open Knell"; Flags: nowait postinstall skipifsilent
