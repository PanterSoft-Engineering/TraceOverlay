; Windows installer, built by ci/package.py:
;   iscc /DVersion=1.2.3 /DSource=<flutter Release dir> windows.iss

[Setup]
AppId={{4ce57f36-5228-49c1-8c40-e72a8b8002d8}
AppName=TraceOverlay
AppVersion={#Version}
AppPublisher=PanterSoft Engineering
DefaultDirName={autopf}\TraceOverlay
DefaultGroupName=TraceOverlay
UninstallDisplayIcon={app}\trace_overlay.exe
; Per-user install by default: no UAC prompt, and the in-app updater can
; overwrite its own files.
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
Compression=lzma2
SolidCompression=yes
; Closes a running copy, which the updater relies on.
CloseApplications=force
WizardStyle=modern

[Files]
Source: "{#Source}\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion

[InstallDelete]
; Stale PyInstaller modules from an older version would shadow new ones.
Type: filesandordirs; Name: "{app}\bridge"

[Icons]
Name: "{group}\TraceOverlay"; Filename: "{app}\trace_overlay.exe"
Name: "{autodesktop}\TraceOverlay"; Filename: "{app}\trace_overlay.exe"; Tasks: desktopicon

[Tasks]
Name: desktopicon; Description: "Create a desktop shortcut"; Flags: unchecked

[Run]
; No skipifsilent: the updater runs /SILENT and expects the app to come back.
Filename: "{app}\trace_overlay.exe"; Description: "Launch TraceOverlay"; Flags: nowait postinstall
