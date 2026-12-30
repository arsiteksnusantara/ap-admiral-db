unit uAppConfig;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, IniFiles, uAppConstants;

type
  // =========================================================================
  // 1. STRUKTUR RECORD KONFIGURASI (SELARAS DENGAN settings.ini)
  // =========================================================================
  TGeneralConfig = record
    Language: string;
    PortableMode: Boolean;
    CheckUpdates: Boolean;
    MaxRecentConnections: Integer;
  end;

  TUiConfig = record
    Theme: string;
    FontName: string;
    FontSize: Integer;
    EditorFontName: string;
    EditorFontSize: Integer;
    GridFontName: string;
    GridFontSize: Integer;
    ShowLineNumbers: Boolean;
    TabColorStripHeight: Integer;
    FocusModeHideSidePanels: Boolean;
  end;

  TQueryConfig = record
    DefaultPageSize: Integer;
    MaxBufferRows: Integer;
    QueryTimeoutSec: Integer;
    MaxHistoryItems: Integer;
    AutoCommit: Boolean;
    FormatUppercaseKeywords: Boolean;
  end;

  TSafetyConfig = record
    WarnProductionWithoutWhere: Boolean;
    RequireDbNameOnProdDrop: Boolean;
    ConfirmBeforeExitActiveTx: Boolean;
  end;

  TAudioConfig = record
    Enabled: Boolean;
    Volume: Integer; // 0..100
    PlayOnQueryDone: Boolean;
    PlayOnQueryError: Boolean;
    PlayOnProdWarning: Boolean;
    PlayOnUiClick: Boolean;
  end;

  TPathsConfig = record
    WorkspaceDb: string;
    AudioDir: string;
    ConfigDir: string;
    SshClientPath: string;
  end;

  // =========================================================================
  // 2. STRUKTUR RECORD TATA LETAK WIN32 (SELARAS DENGAN layout_win32.ini)
  // =========================================================================
  TLayoutConfig = record
    // [MainForm]
    FormLeft: Integer;
    FormTop: Integer;
    FormWidth: Integer;
    FormHeight: Integer;
    WindowState: string; // 'wsNormal', 'wsMaximized'

    // [Panels]
    ObjectExplorerVisible: Boolean;
    ObjectExplorerWidth: Integer;
    ObjectInfoVisible: Boolean;
    ObjectInfoWidth: Integer;
    MainToolbarVisible: Boolean;
    StatusBarVisible: Boolean;

    // [Workspace]
    QueryEditorHeightRatio: Integer; // Persentase 10..90
    ShowResultPaginationBar: Boolean;
    ShowLineNumberGutter: Boolean;
    DefaultTabHeight: Integer;

    // [FocusMode]
    FocusModeActive: Boolean;
    PrevObjectExplorerVisible: Boolean;
    PrevObjectInfoVisible: Boolean;
    PrevMainToolbarVisible: Boolean;

    // [Grid]
    DefaultRowHeight: Integer;
    HeaderHeight: Integer;
    AutoFitColumnMaxWidth: Integer;
  end;

  // =========================================================================
  // 3. PENGELOLA KONFIGURASI APLIKASI (PURE FPC, ZERO LCL)
  // =========================================================================
  TAppConfig = class
  private
    FSettingsFile: string;
    FLayoutFile: string;
    class function ClampInt(AValue, AMin, AMax: Integer): Integer; inline;
    function ResolveRelativePath(const APath: string): string;
  public
    General: TGeneralConfig;
    UI: TUiConfig;
    Query: TQueryConfig;
    Safety: TSafetyConfig;
    Audio: TAudioConfig;
    Paths: TPathsConfig;
    Layout: TLayoutConfig;

    constructor Create(const ASettingsFile: string = '';
      const ALayoutFile: string = '');

    procedure ResetDefaults;
    procedure ResetLayoutDefaults;

    procedure LoadSettings;
    procedure SaveSettings;
    procedure LoadLayout;
    procedure SaveLayout;
    procedure LoadAll;
    procedure SaveAll;
    procedure Load; inline;
    procedure Save; inline;

    // Resolusi path absolut untuk dipakai modul lain
    function GetResolvedWorkspaceDbPath: string;
    function GetResolvedAudioDir: string;
    function GetResolvedConfigDir: string;

    property SettingsFile: string read FSettingsFile;
    property LayoutFile: string read FLayoutFile;
  end;

// Akses singleton global
function AppConfig: TAppConfig;

implementation

var
  GAppConfig: TAppConfig = nil;

function AppConfig: TAppConfig;
begin
  if GAppConfig = nil then
  begin
    GAppConfig := TAppConfig.Create;
    GAppConfig.LoadAll;
  end;
  Result := GAppConfig;
end;

{ TAppConfig }

class function TAppConfig.ClampInt(AValue, AMin, AMax: Integer): Integer; inline;
begin
  if AValue < AMin then
    Result := AMin
  else if AValue > AMax then
    Result := AMax
  else
    Result := AValue;
end;

function TAppConfig.ResolveRelativePath(const APath: string): string;
begin
  if APath = '' then
    Exit(GetAppBaseDir);

  // Jika sudah path absolut (mis. C:\... atau \\server\...), kembalikan langsung
  if (Length(APath) >= 2) and ((APath[2] = ':') or ((APath[1] = '\') and (APath[2] = '\'))) then
    Result := APath
  else
    Result := ExpandFileName(GetAppBaseDir + APath);
end;

constructor TAppConfig.Create(const ASettingsFile, ALayoutFile: string);
begin
  inherited Create;

  if ASettingsFile <> '' then
    FSettingsFile := ASettingsFile
  else
    FSettingsFile := GetAssetConfigPath(FILE_SETTINGS_INI);

  if ALayoutFile <> '' then
    FLayoutFile := ALayoutFile
  else
    FLayoutFile := GetAssetConfigPath(FILE_LAYOUT_INI);

  ResetDefaults;
  ResetLayoutDefaults;
end;

procedure TAppConfig.ResetDefaults;
begin
  General.Language             := LANG_DEFAULT;
  General.PortableMode         := True;
  General.CheckUpdates         := False;
  General.MaxRecentConnections := MAX_RECENT_CONNECTIONS;

  UI.Theme                   := 'Win32Light';
  UI.FontName                := 'Segoe UI';
  UI.FontSize                := 9;
  UI.EditorFontName          := 'Consolas';
  UI.EditorFontSize          := 10;
  UI.GridFontName            := 'Segoe UI';
  UI.GridFontSize            := 9;
  UI.ShowLineNumbers         := True;
  UI.TabColorStripHeight     := DEFAULT_TAB_STRIP_HEIGHT;
  UI.FocusModeHideSidePanels := True;

  Query.DefaultPageSize         := DEFAULT_PAGE_SIZE;
  Query.MaxBufferRows           := DEFAULT_MAX_BUFFER_ROWS;
  Query.QueryTimeoutSec         := DEFAULT_QUERY_TIMEOUT_SEC;
  Query.MaxHistoryItems         := 1000;
  Query.AutoCommit              := True;
  Query.FormatUppercaseKeywords := True;

  Safety.WarnProductionWithoutWhere := True;
  Safety.RequireDbNameOnProdDrop    := True;
  Safety.ConfirmBeforeExitActiveTx  := True;

  Audio.Enabled           := True;
  Audio.Volume            := DEFAULT_AUDIO_VOLUME;
  Audio.PlayOnQueryDone   := True;
  Audio.PlayOnQueryError  := True;
  Audio.PlayOnProdWarning := True;
  Audio.PlayOnUiClick     := False;

  Paths.WorkspaceDb   := DIR_DATA + FILE_WORKSPACE_DB;
  Paths.AudioDir      := DIR_AUDIO;
  Paths.ConfigDir     := DIR_CONFIG;
  Paths.SshClientPath := DEFAULT_SSH_EXE;
end;

procedure TAppConfig.ResetLayoutDefaults;
begin
  Layout.FormLeft                  := 100;
  Layout.FormTop                   := 60;
  Layout.FormWidth                 := 1366;
  Layout.FormHeight                := 768;
  Layout.WindowState               := 'wsNormal';

  Layout.ObjectExplorerVisible     := True;
  Layout.ObjectExplorerWidth       := 260;
  Layout.ObjectInfoVisible         := True;
  Layout.ObjectInfoWidth           := 270;
  Layout.MainToolbarVisible        := True;
  Layout.StatusBarVisible          := True;

  Layout.QueryEditorHeightRatio    := 45;
  Layout.ShowResultPaginationBar   := True;
  Layout.ShowLineNumberGutter      := True;
  Layout.DefaultTabHeight          := 26;

  Layout.FocusModeActive           := False;
  Layout.PrevObjectExplorerVisible := True;
  Layout.PrevObjectInfoVisible     := True;
  Layout.PrevMainToolbarVisible    := True;

  Layout.DefaultRowHeight          := 22;
  Layout.HeaderHeight              := 24;
  Layout.AutoFitColumnMaxWidth     := 320;
end;

procedure TAppConfig.LoadSettings;
var
  Ini: TMemIniFile;
begin
  ResetDefaults;
  if not FileExists(FSettingsFile) then
    Exit;

  // TMemIniFile membaca seluruh file sekaligus ke RAM (jauh lebih cepat di Win64)
  Ini := TMemIniFile.Create(FSettingsFile);
  try
    General.Language             := LowerCase(Trim(Ini.ReadString('General', 'Language', General.Language)));
    General.PortableMode         := Ini.ReadBool('General', 'PortableMode', General.PortableMode);
    General.CheckUpdates         := Ini.ReadBool('General', 'CheckUpdates', General.CheckUpdates);
    General.MaxRecentConnections := ClampInt(Ini.ReadInteger('General', 'MaxRecentConnections', General.MaxRecentConnections), 1, 50);

    // Paksa tema konservatif terang sesuai ketentuan arsitektur
    UI.Theme                   := 'Win32Light';
    UI.FontName                := Ini.ReadString('UI', 'FontName', UI.FontName);
    UI.FontSize                := ClampInt(Ini.ReadInteger('UI', 'FontSize', UI.FontSize), 7, 18);
    UI.EditorFontName          := Ini.ReadString('UI', 'EditorFontName', UI.EditorFontName);
    UI.EditorFontSize          := ClampInt(Ini.ReadInteger('UI', 'EditorFontSize', UI.EditorFontSize), 7, 24);
    UI.GridFontName            := Ini.ReadString('UI', 'GridFontName', UI.GridFontName);
    UI.GridFontSize            := ClampInt(Ini.ReadInteger('UI', 'GridFontSize', UI.GridFontSize), 7, 18);
    UI.ShowLineNumbers         := Ini.ReadBool('UI', 'ShowLineNumbers', UI.ShowLineNumbers);
    UI.TabColorStripHeight     := ClampInt(Ini.ReadInteger('UI', 'TabColorStripHeight', UI.TabColorStripHeight), 2, 8);
    UI.FocusModeHideSidePanels := Ini.ReadBool('UI', 'FocusModeHideSidePanels', UI.FocusModeHideSidePanels);

    Query.DefaultPageSize         := ClampInt(Ini.ReadInteger('Query', 'DefaultPageSize', Query.DefaultPageSize), 10, 50000);
    Query.MaxBufferRows           := ClampInt(Ini.ReadInteger('Query', 'MaxBufferRows', Query.MaxBufferRows), 100, 500000);
    Query.QueryTimeoutSec         := ClampInt(Ini.ReadInteger('Query', 'QueryTimeoutSec', Query.QueryTimeoutSec), 5, 3600);
    Query.MaxHistoryItems         := ClampInt(Ini.ReadInteger('Query', 'MaxHistoryItems', Query.MaxHistoryItems), 50, 50000);
    Query.AutoCommit              := Ini.ReadBool('Query', 'AutoCommit', Query.AutoCommit);
    Query.FormatUppercaseKeywords := Ini.ReadBool('Query', 'FormatUppercaseKeywords', Query.FormatUppercaseKeywords);

    Safety.WarnProductionWithoutWhere := Ini.ReadBool('Safety', 'WarnProductionWithoutWhere', Safety.WarnProductionWithoutWhere);
    Safety.RequireDbNameOnProdDrop    := Ini.ReadBool('Safety', 'RequireDbNameOnProdDrop', Safety.RequireDbNameOnProdDrop);
    Safety.ConfirmBeforeExitActiveTx  := Ini.ReadBool('Safety', 'ConfirmBeforeExitActiveTx', Safety.ConfirmBeforeExitActiveTx);

    Audio.Enabled           := Ini.ReadBool('Audio', 'Enabled', Audio.Enabled);
    Audio.Volume            := ClampInt(Ini.ReadInteger('Audio', 'Volume', Audio.Volume), 0, 100);
    Audio.PlayOnQueryDone   := Ini.ReadBool('Audio', 'PlayOnQueryDone', Audio.PlayOnQueryDone);
    Audio.PlayOnQueryError  := Ini.ReadBool('Audio', 'PlayOnQueryError', Audio.PlayOnQueryError);
    Audio.PlayOnProdWarning := Ini.ReadBool('Audio', 'PlayOnProdWarning', Audio.PlayOnProdWarning);
    Audio.PlayOnUiClick     := Ini.ReadBool('Audio', 'PlayOnUiClick', Audio.PlayOnUiClick);

    Paths.WorkspaceDb   := Ini.ReadString('Paths', 'WorkspaceDb', Paths.WorkspaceDb);
    Paths.AudioDir      := Ini.ReadString('Paths', 'AudioDir', Paths.AudioDir);
    Paths.ConfigDir     := Ini.ReadString('Paths', 'ConfigDir', Paths.ConfigDir);
    Paths.SshClientPath := Ini.ReadString('Paths', 'SshClientPath', Paths.SshClientPath);
  finally
    Ini.Free;
  end;
end;

procedure TAppConfig.SaveSettings;
var
  Ini: TMemIniFile;
begin
  ForceDirectories(ExtractFilePath(FSettingsFile));
  Ini := TMemIniFile.Create(FSettingsFile);
  try
    Ini.WriteString('General', 'Language', General.Language);
    Ini.WriteBool('General', 'PortableMode', General.PortableMode);
    Ini.WriteBool('General', 'CheckUpdates', General.CheckUpdates);
    Ini.WriteInteger('General', 'MaxRecentConnections', General.MaxRecentConnections);

    Ini.WriteString('UI', 'Theme', 'Win32Light');
    Ini.WriteString('UI', 'FontName', UI.FontName);
    Ini.WriteInteger('UI', 'FontSize', UI.FontSize);
    Ini.WriteString('UI', 'EditorFontName', UI.EditorFontName);
    Ini.WriteInteger('UI', 'EditorFontSize', UI.EditorFontSize);
    Ini.WriteString('UI', 'GridFontName', UI.GridFontName);
    Ini.WriteInteger('UI', 'GridFontSize', UI.GridFontSize);
    Ini.WriteBool('UI', 'ShowLineNumbers', UI.ShowLineNumbers);
    Ini.WriteInteger('UI', 'TabColorStripHeight', UI.TabColorStripHeight);
    Ini.WriteBool('UI', 'FocusModeHideSidePanels', UI.FocusModeHideSidePanels);

    Ini.WriteInteger('Query', 'DefaultPageSize', Query.DefaultPageSize);
    Ini.WriteInteger('Query', 'MaxBufferRows', Query.MaxBufferRows);
    Ini.WriteInteger('Query', 'QueryTimeoutSec', Query.QueryTimeoutSec);
    Ini.WriteInteger('Query', 'MaxHistoryItems', Query.MaxHistoryItems);
    Ini.WriteBool('Query', 'AutoCommit', Query.AutoCommit);
    Ini.WriteBool('Query', 'FormatUppercaseKeywords', Query.FormatUppercaseKeywords);

    Ini.WriteBool('Safety', 'WarnProductionWithoutWhere', Safety.WarnProductionWithoutWhere);
    Ini.WriteBool('Safety', 'RequireDbNameOnProdDrop', Safety.RequireDbNameOnProdDrop);
    Ini.WriteBool('Safety', 'ConfirmBeforeExitActiveTx', Safety.ConfirmBeforeExitActiveTx);

    Ini.WriteBool('Audio', 'Enabled', Audio.Enabled);
    Ini.WriteInteger('Audio', 'Volume', ClampInt(Audio.Volume, 0, 100));
    Ini.WriteBool('Audio', 'PlayOnQueryDone', Audio.PlayOnQueryDone);
    Ini.WriteBool('Audio', 'PlayOnQueryError', Audio.PlayOnQueryError);
    Ini.WriteBool('Audio', 'PlayOnProdWarning', Audio.PlayOnProdWarning);
    Ini.WriteBool('Audio', 'PlayOnUiClick', Audio.PlayOnUiClick);

    Ini.WriteString('Paths', 'WorkspaceDb', Paths.WorkspaceDb);
    Ini.WriteString('Paths', 'AudioDir', Paths.AudioDir);
    Ini.WriteString('Paths', 'ConfigDir', Paths.ConfigDir);
    Ini.WriteString('Paths', 'SshClientPath', Paths.SshClientPath);

    Ini.UpdateFile;
  finally
    Ini.Free;
  end;
end;

procedure TAppConfig.LoadLayout;
var
  Ini: TMemIniFile;
begin
  ResetLayoutDefaults;
  if not FileExists(FLayoutFile) then
    Exit;

  Ini := TMemIniFile.Create(FLayoutFile);
  try
    Layout.FormLeft    := Ini.ReadInteger('MainForm', 'Left', Layout.FormLeft);
    Layout.FormTop     := Ini.ReadInteger('MainForm', 'Top', Layout.FormTop);
    Layout.FormWidth   := ClampInt(Ini.ReadInteger('MainForm', 'Width', Layout.FormWidth), 800, 7680);
    Layout.FormHeight  := ClampInt(Ini.ReadInteger('MainForm', 'Height', Layout.FormHeight), 600, 4320);
    Layout.WindowState := Ini.ReadString('MainForm', 'WindowState', Layout.WindowState);

    Layout.ObjectExplorerVisible := Ini.ReadBool('Panels', 'ObjectExplorerVisible', Layout.ObjectExplorerVisible);
    Layout.ObjectExplorerWidth   := ClampInt(Ini.ReadInteger('Panels', 'ObjectExplorerWidth', Layout.ObjectExplorerWidth), 160, 600);
    Layout.ObjectInfoVisible     := Ini.ReadBool('Panels', 'ObjectInfoVisible', Layout.ObjectInfoVisible);
    Layout.ObjectInfoWidth       := ClampInt(Ini.ReadInteger('Panels', 'ObjectInfoWidth', Layout.ObjectInfoWidth), 180, 600);
    Layout.MainToolbarVisible    := Ini.ReadBool('Panels', 'MainToolbarVisible', Layout.MainToolbarVisible);
    Layout.StatusBarVisible      := Ini.ReadBool('Panels', 'StatusBarVisible', Layout.StatusBarVisible);

    Layout.QueryEditorHeightRatio  := ClampInt(Ini.ReadInteger('Workspace', 'QueryEditorHeightRatio', Layout.QueryEditorHeightRatio), 15, 85);
    Layout.ShowResultPaginationBar := Ini.ReadBool('Workspace', 'ShowResultPaginationBar', Layout.ShowResultPaginationBar);
    Layout.ShowLineNumberGutter    := Ini.ReadBool('Workspace', 'ShowLineNumberGutter', Layout.ShowLineNumberGutter);
    Layout.DefaultTabHeight        := ClampInt(Ini.ReadInteger('Workspace', 'DefaultTabHeight', Layout.DefaultTabHeight), 20, 40);

    Layout.FocusModeActive           := Ini.ReadBool('FocusMode', 'Active', Layout.FocusModeActive);
    Layout.PrevObjectExplorerVisible := Ini.ReadBool('FocusMode', 'PrevObjectExplorerVisible', Layout.PrevObjectExplorerVisible);
    Layout.PrevObjectInfoVisible     := Ini.ReadBool('FocusMode', 'PrevObjectInfoVisible', Layout.PrevObjectInfoVisible);
    Layout.PrevMainToolbarVisible    := Ini.ReadBool('FocusMode', 'PrevMainToolbarVisible', Layout.PrevMainToolbarVisible);

    Layout.DefaultRowHeight      := ClampInt(Ini.ReadInteger('Grid', 'DefaultRowHeight', Layout.DefaultRowHeight), 18, 48);
    Layout.HeaderHeight          := ClampInt(Ini.ReadInteger('Grid', 'HeaderHeight', Layout.HeaderHeight), 20, 48);
    Layout.AutoFitColumnMaxWidth := ClampInt(Ini.ReadInteger('Grid', 'AutoFitColumnMaxWidth', Layout.AutoFitColumnMaxWidth), 100, 1000);
  finally
    Ini.Free;
  end;
end;

procedure TAppConfig.SaveLayout;
var
  Ini: TMemIniFile;
begin
  ForceDirectories(ExtractFilePath(FLayoutFile));
  Ini := TMemIniFile.Create(FLayoutFile);
  try
    Ini.WriteInteger('MainForm', 'Left', Layout.FormLeft);
    Ini.WriteInteger('MainForm', 'Top', Layout.FormTop);
    Ini.WriteInteger('MainForm', 'Width', Layout.FormWidth);
    Ini.WriteInteger('MainForm', 'Height', Layout.FormHeight);
    Ini.WriteString('MainForm', 'WindowState', Layout.WindowState);

    Ini.WriteBool('Panels', 'ObjectExplorerVisible', Layout.ObjectExplorerVisible);
    Ini.WriteInteger('Panels', 'ObjectExplorerWidth', Layout.ObjectExplorerWidth);
    Ini.WriteBool('Panels', 'ObjectInfoVisible', Layout.ObjectInfoVisible);
    Ini.WriteInteger('Panels', 'ObjectInfoWidth', Layout.ObjectInfoWidth);
    Ini.WriteBool('Panels', 'MainToolbarVisible', Layout.MainToolbarVisible);
    Ini.WriteBool('Panels', 'StatusBarVisible', Layout.StatusBarVisible);

    Ini.WriteInteger('Workspace', 'QueryEditorHeightRatio', Layout.QueryEditorHeightRatio);
    Ini.WriteBool('Workspace', 'ShowResultPaginationBar', Layout.ShowResultPaginationBar);
    Ini.WriteBool('Workspace', 'ShowLineNumberGutter', Layout.ShowLineNumberGutter);
    Ini.WriteInteger('Workspace', 'DefaultTabHeight', Layout.DefaultTabHeight);

    Ini.WriteBool('FocusMode', 'Active', Layout.FocusModeActive);
    Ini.WriteBool('FocusMode', 'PrevObjectExplorerVisible', Layout.PrevObjectExplorerVisible);
    Ini.WriteBool('FocusMode', 'PrevObjectInfoVisible', Layout.PrevObjectInfoVisible);
    Ini.WriteBool('FocusMode', 'PrevMainToolbarVisible', Layout.PrevMainToolbarVisible);

    Ini.WriteInteger('Grid', 'DefaultRowHeight', Layout.DefaultRowHeight);
    Ini.WriteInteger('Grid', 'HeaderHeight', Layout.HeaderHeight);
    Ini.WriteInteger('Grid', 'AutoFitColumnMaxWidth', Layout.AutoFitColumnMaxWidth);

    Ini.UpdateFile;
  finally
    Ini.Free;
  end;
end;

procedure TAppConfig.LoadAll;
begin
  LoadSettings;
  LoadLayout;
end;

procedure TAppConfig.SaveAll;
begin
  SaveSettings;
  SaveLayout;
end;

procedure TAppConfig.Load; inline;
begin
  LoadAll;
end;

procedure TAppConfig.Save; inline;
begin
  SaveAll;
end;

function TAppConfig.GetResolvedWorkspaceDbPath: string;
begin
  Result := ResolveRelativePath(Paths.WorkspaceDb);
end;

function TAppConfig.GetResolvedAudioDir: string;
begin
  Result := IncludeTrailingPathDelimiter(ResolveRelativePath(Paths.AudioDir));
end;

function TAppConfig.GetResolvedConfigDir: string;
begin
  Result := IncludeTrailingPathDelimiter(ResolveRelativePath(Paths.ConfigDir));
end;

finalization
  FreeAndNil(GAppConfig);

end.
