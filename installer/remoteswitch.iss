#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef Ue4ssDir
  #error Pass /DUe4ssDir=<folder with dwmapi.dll and ue4ss\> (pack.py does it)
#endif
#define Win64 "{app}\Voyage\Binaries\Win64"
#define ModDir "{app}\Voyage\Binaries\Win64\ue4ss\Mods\RemoteSwitch"

[Setup]
AppId={{6F2B8C1E-4D7A-4B9E-9C3F-2A8E5D1B7C40}
AppName=RemoteSwitch
AppVersion={#AppVersion}
AppPublisher=Bemno
AppContact=bemno@tutamail.com
AppPublisherURL=https://github.com/Bemno/RemoteSwitch
UninstallDisplayName=RemoteSwitch, mod for The Last Caretaker
DefaultDirName={code:GameDir}
AppendDefaultDirName=no
DirExistsWarning=no
UsePreviousAppDir=yes
DisableProgramGroupPage=yes
PrivilegesRequired=admin
PrivilegesRequiredOverridesAllowed=commandline
OutputDir=..\dist
OutputBaseFilename=RemoteSwitch-Setup-{#AppVersion}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes

[Messages]
SelectDirLabel3=Select the folder where The Last Caretaker is installed (it contains Voyage.exe).

[Files]
; UE4SS is only added when missing, so an existing UE4SS (e.g. from Caretakers Multiplayer) is left alone.
Source: "{#Ue4ssDir}\dwmapi.dll"; DestDir: "{#Win64}"; Flags: onlyifdoesntexist uninsneveruninstall
Source: "{#Ue4ssDir}\ue4ss\*"; DestDir: "{#Win64}\ue4ss"; Flags: recursesubdirs onlyifdoesntexist uninsneveruninstall
Source: "..\RemoteSwitch\Scripts\main.lua"; DestDir: "{#ModDir}\Scripts"; Flags: ignoreversion
Source: "enabled.txt"; DestDir: "{#ModDir}"; Flags: ignoreversion

[Code]
const
  GameExe = 'Voyage\Binaries\Win64\VoyageSteam-Win64-Shipping.exe';

function HasGame(Dir: String): Boolean;
begin
  Result := (Dir <> '') and FileExists(AddBackslash(Dir) + GameExe);
end;

function FromLibraries(SteamDir: String): String;
var
  Lines: TArrayOfString;
  I, P: Integer;
  Line, Lib: String;
begin
  Result := '';
  if not LoadStringsFromFile(AddBackslash(SteamDir) + 'steamapps\libraryfolders.vdf', Lines) then Exit;
  for I := 0 to GetArrayLength(Lines) - 1 do
  begin
    Line := Trim(Lines[I]);
    if Pos('"path"', Lowercase(Line)) = 1 then
    begin
      Lib := Trim(Copy(Line, 7, Length(Line)));
      P := Pos('"', Lib);
      if P > 0 then
      begin
        Lib := Copy(Lib, P + 1, Length(Lib));
        P := Pos('"', Lib);
        if P > 0 then Lib := Copy(Lib, 1, P - 1);
        StringChangeEx(Lib, '\\', '\', True);
        Lib := AddBackslash(Lib) + 'steamapps\common\Voyage';
        if HasGame(Lib) then
        begin
          Result := Lib;
          Exit;
        end;
      end;
    end;
  end;
end;

function GameDir(Param: String): String;
var
  Steam: String;
begin
  Result := '';
  if RegQueryStringValue(HKCU, 'Software\Valve\Steam', 'SteamPath', Steam) then
  begin
    StringChangeEx(Steam, '/', '\', True);
    Result := FromLibraries(Steam);
  end;
  if (Result = '') and RegQueryStringValue(HKLM, 'SOFTWARE\WOW6432Node\Valve\Steam', 'InstallPath', Steam) then
    Result := FromLibraries(Steam);
  if (Result = '') and RegQueryStringValue(HKLM, 'SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Steam App 1783560', 'InstallLocation', Steam) and HasGame(Steam) then
    Result := Steam;
  if Result = '' then
    Result := ExpandConstant('{commonpf32}\Steam\steamapps\common\Voyage');
end;

function NextButtonClick(CurPageID: Integer): Boolean;
begin
  Result := True;
  if (CurPageID = wpSelectDir) and not HasGame(WizardDirValue) then
  begin
    MsgBox('The Last Caretaker was not found in this folder. Pick the folder that contains Voyage.exe.', mbError, MB_OK);
    Result := False;
  end;
end;
