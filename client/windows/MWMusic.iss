#ifdef TestInstance
  #define ProductName "MW Music Installer Test"
  #define ProductId "MWMusic.Installer.Test"
#else
  #define ProductName "MW Music"
  #define ProductId "MWMusic.Installer"
#endif
#define ClientHash GetSHA256OfFile(PayloadDir + "\MWMusic.lua")

[Setup]
AppId={#ProductId}
AppName={#ProductName}
AppVersion={#ProductVersion}
AppPublisher=MW Music
AppPublisherURL=https://github.com/ElGamer7876/mw-music
DefaultDirName={localappdata}\Programs\{#ProductName}
PrivilegesRequired=lowest
MinVersion=10.0
DisableWelcomePage=no
DisableDirPage=yes
DisableProgramGroupPage=yes
CloseApplications=no
RestartApplications=no
SetupMutex={#ProductId}
WizardStyle=modern dynamic
SetupIconFile={#PayloadDir}\MWMusic.ico
UninstallDisplayIcon={app}\MWMusic.ico
OutputDir={#OutputFolder}
OutputBaseFilename=MWMusic-Setup
Compression=lzma2

[Files]
Source: "{#PayloadDir}\MWMusic.ico"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#PayloadDir}\MWMusic.lua"; DestDir: "{code:InstalledLuaFolder}"; Flags: ignoreversion uninsneveruninstall; BeforeInstall: CheckLuaDestination

[Registry]
Root: HKCU; Subkey: "Software\{#ProductId}"; ValueType: string; ValueName: "GameData"; ValueData: "{code:SelectedFolder|0}"; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: HKCU; Subkey: "Software\{#ProductId}"; ValueType: string; ValueName: "LoaderStartup"; ValueData: "{code:SelectedFolder|1}"; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: HKCU; Subkey: "Software\{#ProductId}"; ValueType: string; ValueName: "LuaSHA256"; ValueData: "{#ClientHash}"; Flags: uninsdeletevalue uninsdeletekeyifempty

[Run]
Filename: "{code:InstalledLuaFolder}"; Description: "Open the installed Lua folder"; Flags: shellexec postinstall nowait skipifsilent

[Code]
var
  Folders: TInputDirWizardPage;
  StartupEdit: TNewEdit;
  Detected: TNewComboBox;
  InstalledData, InstalledStartup, ExpectedHash, LegacyManifest, LegacyProof: String;

procedure AddExisting(const Path: String; Paths: TStrings);
begin
  if DirExists(Path) and (Paths.IndexOf(Path) < 0) then Paths.Add(Path);
end;

function VdfValue(const Line, Key: String): String;
var
  Text, Prefix: String;
  ClosingQuote: Integer;
begin
  Result := '';
  Prefix := '"' + Key + '"';
  Text := Trim(Line);
  if Copy(Text, 1, Length(Prefix)) <> Prefix then Exit;
  Text := Trim(Copy(Text, Length(Prefix) + 1, Length(Text)));
  if Copy(Text, 1, 1) <> '"' then Exit;
  Delete(Text, 1, 1);
  ClosingQuote := Pos('"', Text);
  if ClosingQuote = 0 then Exit;
  Result := Copy(Text, 1, ClosingQuote - 1);
  StringChangeEx(Result, '\\', '\', True);
end;

procedure AddGameFolders(const Root: String; Paths: TStrings);
var
  Profiles: TArrayOfString;
  Index: Integer;
  Profile: String;
begin
  SetArrayLength(Profiles, 4);
  Profiles[0] := 'miniworddata410';
  Profiles[1] := 'miniworddata999';
  Profiles[2] := 'miniworlddata410';
  Profiles[3] := 'miniworlddata999';
  for Index := 0 to GetArrayLength(Profiles) - 1 do
  begin
    Profile := AddBackslash(Root) + Profiles[Index];
    if DirExists(Profile + '\data') then
      AddExisting(Profile + '\data', Paths)
    else if DirExists(Profile + '\http') then
      AddExisting(Profile, Paths);
  end;
end;

procedure FindGameData(Paths: TStrings);
var
  SteamPath, Name, Game, Manifests, Library: String;
  Lines: TArrayOfString;
  Libraries: TStringList;
  Index, Entry: Integer;
begin
  AddGameFolders(GetEnv('APPDATA'), Paths);
  if not RegQueryStringValue(HKCU, 'Software\Valve\Steam', 'SteamPath', SteamPath) then
    SteamPath := ExpandConstant('{commonpf32}\Steam');
  StringChangeEx(SteamPath, '/', '\', True);
  Libraries := TStringList.Create;
  try
    AddExisting(SteamPath, Libraries);
    if LoadStringsFromFile(AddBackslash(SteamPath) + 'steamapps\libraryfolders.vdf', Lines) then
      for Index := 0 to GetArrayLength(Lines) - 1 do
      begin
        Library := VdfValue(Lines[Index], 'path');
        if Library <> '' then AddExisting(Library, Libraries);
      end;
    for Entry := 0 to Libraries.Count - 1 do
    begin
      Manifests := AddBackslash(Libraries[Entry]) + 'steamapps\';
      if LoadStringsFromFile(Manifests + 'appmanifest_814480.acf', Lines) then
        for Index := 0 to GetArrayLength(Lines) - 1 do
        begin
          Name := VdfValue(Lines[Index], 'installdir');
          if (Name <> '') and (Name <> '.') and (Name <> '..') and
             (Pos('\', Name) = 0) and (Pos('/', Name) = 0) and (Pos(':', Name) = 0) then
          begin
            Game := Manifests + 'common\' + Name;
            AddExisting(Game + '\data', Paths);
            AddGameFolders(Game, Paths);
            Break;
          end;
        end;
    end;
  finally
    Libraries.Free;
  end;
end;

function SelectedFolder(const Index: String): String;
begin
  if Index = '1' then
    Result := Trim(StartupEdit.Text)
  else
    Result := Trim(Folders.Values[0]);
end;

function InstalledLuaFolder(const Unused: String): String;
begin
  Result := SelectedFolder('1');
  if Result = '' then
    Result := AddBackslash(SelectedFolder('0')) + 'http\mw_music';
end;

procedure SelectDetected(Sender: TObject);
begin
  if Detected.ItemIndex >= 0 then
    Folders.Values[0] := Detected.Items[Detected.ItemIndex];
end;

procedure BrowseStartup(Sender: TObject);
var
  Folder: String;
begin
  Folder := SelectedFolder('1');
  if BrowseForFolder('Choose the Lua loader startup folder', Folder, False) then
    StartupEdit.Text := Folder;
end;

procedure InitializeWizard;
var
  StartupLabel, LabelFound: TNewStaticText;
  StartupBrowse: TNewButton;
begin
  RegQueryStringValue(HKCU, 'Software\{#ProductId}', 'GameData', InstalledData);
  RegQueryStringValue(HKCU, 'Software\{#ProductId}', 'LoaderStartup', InstalledStartup);
  Folders := CreateInputDirPage(wpWelcome, 'Mini World folders', 'Choose where to install MW Music',
    'Select the data folder used by Mini World. The optional second folder is for a loader that supports automatic startup.',
    False, '');
  Folders.Add('Mini World data folder');
  StartupLabel := TNewStaticText.Create(Folders);
  StartupLabel.Parent := Folders.Surface;
  StartupLabel.Caption := 'Lua loader startup folder (optional)';
  StartupLabel.Top := Folders.Edits[0].Top + Folders.Edits[0].Height + ScaleY(12);
  StartupEdit := TNewEdit.Create(Folders);
  StartupEdit.Parent := Folders.Surface;
  StartupEdit.SetBounds(Folders.Edits[0].Left, StartupLabel.Top + StartupLabel.Height + ScaleY(4),
    Folders.Edits[0].Width, Folders.Edits[0].Height);
  StartupLabel.FocusControl := StartupEdit;
  StartupBrowse := TNewButton.Create(Folders);
  StartupBrowse.Parent := Folders.Surface;
  StartupBrowse.SetBounds(Folders.Buttons[0].Left, StartupEdit.Top, Folders.Buttons[0].Width, Folders.Buttons[0].Height);
  StartupBrowse.Caption := Folders.Buttons[0].Caption;
  StartupBrowse.OnClick := @BrowseStartup;
  Folders.Values[0] := ExpandConstant('{param:GameData|}');
  StartupEdit.Text := ExpandConstant('{param:LoaderStartup|}');
  if InstalledData <> '' then
  begin
    Folders.Values[0] := InstalledData;
    StartupEdit.Text := InstalledStartup;
    Folders.Edits[0].ReadOnly := True;
    Folders.Buttons[0].Enabled := False;
    StartupEdit.ReadOnly := True;
    StartupBrowse.Enabled := False;
    Exit;
  end;

  LabelFound := TNewStaticText.Create(Folders);
  LabelFound.Parent := Folders.Surface;
  LabelFound.Caption := 'Detected folders';
  LabelFound.Top := StartupEdit.Top + StartupEdit.Height + ScaleY(12);
  Detected := TNewComboBox.Create(Folders);
  Detected.Parent := Folders.Surface;
  Detected.Left := Folders.Edits[0].Left;
  Detected.Top := LabelFound.Top + LabelFound.Height + ScaleY(5);
  Detected.Width := Folders.SurfaceWidth;
  Detected.Style := csDropDownList;
  Detected.OnChange := @SelectDetected;
  FindGameData(Detected.Items);
  LabelFound.Visible := Detected.Items.Count > 0;
  Detected.Visible := Detected.Items.Count > 0;
  if Detected.Items.Count = 0 then Exit;
  if Folders.Values[0] = '' then
  begin
    Detected.ItemIndex := 0;
    SelectDetected(Detected);
  end;
end;

function LegacyValue(const Json, Field: String): String;
var
  Prefix: String;
  Start, Index: Integer;
begin
  Result := '';
  Prefix := '"' + Field + '":"';
  Start := Pos(Prefix, Json);
  if Start = 0 then Exit;
  Index := Start + Length(Prefix);
  while Index <= Length(Json) do
  begin
    if Json[Index] = '"' then Exit;
    if Json[Index] = '\' then
    begin
      Index := Index + 1;
      if (Index > Length(Json)) or (Json[Index] <> '\') then Break;
    end;
    Result := Result + Json[Index];
    Index := Index + 1;
  end;
  Result := '';
end;

function LuaDestinationError: String;
var
  Target: String;
begin
  Result := '';
  Target := AddBackslash(InstalledLuaFolder('')) + 'MWMusic.lua';
  if DirExists(Target) then
    Result := 'A folder named MWMusic.lua occupies the selected destination.'
  else if FileExists(Target) then
  begin
    if ExpectedHash = '' then
      Result := 'There is already an unmanaged MWMusic.lua at the destination.'
    else if CompareText(GetSHA256OfFile(Target), ExpectedHash) <> 0 then
      Result := 'The installed Lua file was modified. Setup has preserved it.';
  end;
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  LegacyLines: TArrayOfString;
  LegacySize: Int64;
  LegacyTarget, Target: String;
begin
  if not DirExists(SelectedFolder('0')) then
  begin
    Result := 'Choose an existing Mini World data folder.';
    Exit;
  end;
  if (SelectedFolder('1') <> '') and not DirExists(SelectedFolder('1')) then
  begin
    Result := 'Choose the existing startup folder documented by your Lua loader, or leave it blank.';
    Exit;
  end;
  ExpectedHash := '';
  LegacyProof := '';
  if InstalledData <> '' then
    RegQueryStringValue(HKCU, 'Software\{#ProductId}', 'LuaSHA256', ExpectedHash)
  else
  begin
    LegacyManifest := AddBackslash(SelectedFolder('0')) + 'http\mw_music\installation.json';
    if FileSize64(LegacyManifest, LegacySize) and (LegacySize <= 8192) and
       LoadStringsFromFile(LegacyManifest, LegacyLines) and (GetArrayLength(LegacyLines) = 1) then
    begin
      LegacyTarget := LegacyValue(LegacyLines[0], 'target');
      Target := AddBackslash(InstalledLuaFolder('')) + 'MWMusic.lua';
      if (Pos('"version":1', LegacyLines[0]) > 0) and (CompareText(LegacyTarget, Target) = 0) then
      begin
        ExpectedHash := LegacyValue(LegacyLines[0], 'sha');
        if Length(ExpectedHash) = 64 then LegacyProof := GetSHA256OfFile(LegacyManifest);
      end;
    end;
  end;
  Result := LuaDestinationError;
end;

procedure CheckLuaDestination;
var
  ErrorText: String;
begin
  ErrorText := LuaDestinationError;
  if ErrorText <> '' then RaiseException(ErrorText);
end;

procedure CurStepChanged(Step: TSetupStep);
begin
  if (Step = ssPostInstall) and (LegacyProof <> '') and FileExists(LegacyManifest) then
    if CompareText(LegacyProof, GetSHA256OfFile(LegacyManifest)) = 0 then DeleteFile(LegacyManifest);
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  DataFolder, StartupFolder, Target, ManagedHash: String;
begin
  if CurUninstallStep <> usUninstall then Exit;
  if not RegQueryStringValue(HKCU, 'Software\{#ProductId}', 'GameData', DataFolder) then Exit;
  RegQueryStringValue(HKCU, 'Software\{#ProductId}', 'LoaderStartup', StartupFolder);
  if StartupFolder = '' then StartupFolder := AddBackslash(DataFolder) + 'http\mw_music';
  Target := AddBackslash(StartupFolder) + 'MWMusic.lua';
  if not FileExists(Target) then Exit;
  if not RegQueryStringValue(HKCU, 'Software\{#ProductId}', 'LuaSHA256', ManagedHash) or
     (CompareText(ManagedHash, GetSHA256OfFile(Target)) <> 0) then
    RaiseException('The installed Lua file was modified. Uninstall has preserved it.');
  if not DeleteFile(Target) then
    RaiseException('Could not remove MWMusic.lua. Close the Lua loader and try again.');
end;
