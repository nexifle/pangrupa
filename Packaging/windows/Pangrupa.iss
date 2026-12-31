[Setup]
AppId=com.nexifle.pangrupa.local
AppName=Pangrupa
AppVersion={#AppVersion}
AppPublisher=Nexifle Labs
VersionInfoVersion={#AppVersion}
PrivilegesRequired=lowest
DefaultDirName={localappdata}\Programs\Pangrupa
DisableProgramGroupPage=yes
DisableDirPage=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.19041
WizardStyle=modern
ShowLanguageDialog=yes
SetupIconFile={#Payload}\Pangrupa.ico
UninstallDisplayIcon={app}\pangrupa.exe
LicenseFile={#Payload}\licenses\LICENSE.txt
Compression=lzma2
SolidCompression=yes
RestartApplications=no

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"
Name: "id"; MessagesFile: "Indonesian.isl"

[CustomMessages]
en.Licenses=Licenses and notices
id.Licenses=Lisensi dan atribusi
en.OpenApp=Open Pangrupa in your default browser
id.OpenApp=Buka Pangrupa di peramban utama Anda

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; Flags: unchecked

[Files]
Source: "{#Payload}\pangrupa.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Payload}\*.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Payload}\licenses\*.txt"; DestDir: "{app}\licenses"; Flags: ignoreversion

[Icons]
Name: "{userprograms}\Pangrupa\Pangrupa"; Filename: "{app}\pangrupa.exe"; WorkingDir: "{app}"
Name: "{userprograms}\Pangrupa\{cm:Licenses}"; Filename: "{app}\licenses"
Name: "{userdesktop}\Pangrupa"; Filename: "{app}\pangrupa.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\pangrupa.exe"; Description: "{cm:OpenApp}"; Flags: nowait postinstall skipifsilent
