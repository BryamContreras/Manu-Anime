#define AppName "Manu Anime"
#define AppExe "manu_anime.exe"
#define ReleaseDir AddBackslash(SourcePath) + "..\build\windows\x64\runner\Release"
#define FullVersion GetFileVersionString(ReleaseDir + "\" + AppExe)
#define BuildSeparator Pos("+", FullVersion)
#define AppVersion (BuildSeparator > 0 ? Copy(FullVersion, 1, BuildSeparator - 1) : FullVersion)

[Setup]
AppId={{8F130FA5-FDF8-495E-9137-F06EB6242456}
AppName={#AppName}
AppPublisher={#AppName}
AppVersion={#FullVersion}
VersionInfoVersion={#GetVersionNumbersString(ReleaseDir + "\" + AppExe)}
DefaultDirName={localappdata}\Programs\{#AppName}
DisableProgramGroupPage=yes
UninstallDisplayIcon={app}\{#AppExe}
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
SetupIconFile=..\windows\runner\resources\app_icon.ico
OutputDir=..\build\windows-installer
OutputBaseFilename=Manu-Anime-{#AppVersion}-Windows-x64-Setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern

[Languages]
Name: "spanish"; MessagesFile: "compiler:Languages\Spanish.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
; The ANGLE archive includes an unused debug-only zlib.dll.
Source: "{#ReleaseDir}\*"; DestDir: "{app}"; Excludes: "\zlib.dll"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "third-party-notices.txt"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\{#AppName}"; Filename: "{app}\{#AppExe}"; WorkingDir: "{app}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; WorkingDir: "{app}"; Tasks: desktopicon
