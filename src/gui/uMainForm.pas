unit uMainForm;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, Dialogs, ComCtrls, StdCtrls,
  ExtCtrls, Menus,
  uAppConstants, uAppConfig, uDbTypes, uDbInterfaces, uWorkspaceStore,
  uAudioManager, uWin32LightStyle, uDlgOptions, uDlgQueryHistory,
  uFrameObjExplorer, uFrameObjInfo, uFrameQueryTab;

type
  // =========================================================================
  // FORM UTAMA APLIKASI (MULTI-TAB WORKSPACE + EXPLORER + OBJECT INSPECTOR)
  // =========================================================================
  TMainForm = class(TForm)
    btnCloseTab: TButton;
    btnNewConn: TButton;
    btnNewQuery: TButton;
    btnOptions: TButton;
    btnQueryHistory: TButton;
    btnVisualQuery: TButton;
    miAbout: TMenuItem;
    miCancelQuery: TMenuItem;
    miCloseTab: TMenuItem;
    miEdit: TMenuItem;
    miExit: TMenuItem;
    miFile: TMenuItem;
    miFileSep1: TMenuItem;
    miHelp: TMenuItem;
    miNewConn: TMenuItem;
    miNewQueryTab: TMenuItem;
    miOptions: TMenuItem;
    miQuery: TMenuItem;
    miQueryHistory: TMenuItem;
    miQuerySep1: TMenuItem;
    miRunQuery: TMenuItem;
    miRunScript: TMenuItem;
    miToggleExplorer: TMenuItem;
    miToggleObjInfo: TMenuItem;
    miView: TMenuItem;
    miVisualQuery: TMenuItem;
    mmMain: TMainMenu;
    pcWorkspace: TPageControl;
    pnlEnvBadge: TPanel;
    pnlLeft: TPanel;
    pnlRight: TPanel;
    pnlTopBar: TPanel;
    sbMain: TStatusBar;
    splLeft: TSplitter;
    splRight: TSplitter;
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure FormShow(Sender: TObject);
    procedure miAboutClick(Sender: TObject);
    procedure miCancelQueryClick(Sender: TObject);
    procedure miCloseTabClick(Sender: TObject);
    procedure miExitClick(Sender: TObject);
    procedure miNewConnClick(Sender: TObject);
    procedure miNewQueryTabClick(Sender: TObject);
    procedure miOptionsClick(Sender: TObject);
    procedure miQueryHistoryClick(Sender: TObject);
    procedure miRunQueryClick(Sender: TObject);
    procedure miRunScriptClick(Sender: TObject);
    procedure miToggleExplorerClick(Sender: TObject);
    procedure miToggleObjInfoClick(Sender: TObject);
    procedure miVisualQueryClick(Sender: TObject);
    procedure pcWorkspaceChange(Sender: TObject);
  private
    FExplorer: TFrameObjExplorer;
    FObjInfo: TFrameObjInfo;
    FTabCounter: Integer;
    FActiveConn: IDbConnection;

    function GetActiveQueryTab: TFrameQueryTab;
    function CreateQueryTab(const AConn: IDbConnection;
      const ATitle: string = ''): TFrameQueryTab;
    procedure CloseQueryTab(ATab: TTabSheet);
    procedure UpdateActiveConnUI(const AConn: IDbConnection);
    procedure UpdateStatusText(const AText: string); inline;

    procedure OnExplorerConnectionChanged(Sender: TObject;
      const AConn: IDbConnection);
    procedure OnExplorerObjectSelected(Sender: TObject;
      const AConn: IDbConnection; const ASchema, AObjName: string;
      AKind: TExplorerNodeKind);
    procedure OnExplorerBrowseTable(Sender: TObject;
      const AConn: IDbConnection; const ASchema, AObjName: string;
      AKind: TExplorerNodeKind);
    procedure OnExplorerNewQuery(Sender: TObject;
      const AConn: IDbConnection);
    procedure OnExplorerVisualQuery(Sender: TObject;
      const AConn: IDbConnection; const ASchema, AObjName: string;
      AKind: TExplorerNodeKind);
    procedure OnExplorerTableSchemaChanged(Sender: TObject;
      const AConn: IDbConnection; const ASchema, AObjName: string;
      AKind: TExplorerNodeKind);
    procedure OnQueryTabStatusChange(Sender: TObject; const AStatusText: string);
  public
  end;

var
  MainForm: TMainForm;

implementation

{$R *.lfm}

{ TMainForm }

procedure TMainForm.FormCreate(Sender: TObject);
begin
  FTabCounter := 0;
  FActiveConn := nil;
  Caption := APP_NAME + ' ' + APP_VERSION;

  // Muat konfigurasi & buka database workspace SQLite
  AppConfig.Load;
  try
    if WorkspaceStore.Open then
      sbMain.Panels[3].Text := 'Workspace OK'
    else
      sbMain.Panels[3].Text := 'Workspace Gagal';
  except
    on E: Exception do
    begin
      sbMain.Panels[3].Text := 'Workspace Error';
      MessageDlg('Workspace Error', E.Message, mtError, [mbOK], 0);
    end;
  end;

  // Pasang Frame Object Explorer di sisi kiri
  FExplorer := TFrameObjExplorer.Create(Self);
  FExplorer.Parent := pnlLeft;
  FExplorer.Align := alClient;
  FExplorer.OnConnectionChanged  := @OnExplorerConnectionChanged;
  FExplorer.OnObjectSelected     := @OnExplorerObjectSelected;
  FExplorer.OnBrowseTable        := @OnExplorerBrowseTable;
  FExplorer.OnNewQuery           := @OnExplorerNewQuery;
  FExplorer.OnVisualQuery        := @OnExplorerVisualQuery;
  FExplorer.OnTableSchemaChanged := @OnExplorerTableSchemaChanged;

  // Pasang Frame Informasi Objek di sisi kanan
  FObjInfo := TFrameObjInfo.Create(Self);
  FObjInfo.Parent := pnlRight;
  FObjInfo.Align := alClient;

  UpdateActiveConnUI(nil);
end;

procedure TMainForm.FormShow(Sender: TObject);
begin
  LightStyle.ApplyWindowChrome(Handle);

  // Inisialisasi audio BASS setelah handle jendela utama tersedia
  AudioMgr.Initialize(Handle);
  AudioMgr.ApplyConfig;

  FExplorer.ApplyLightTheme;
  FObjInfo.ApplyLightTheme;
  FExplorer.LoadConnections;

  if pcWorkspace.PageCount = 0 then
    CreateQueryTab(nil, 'Kueri 1');
end;

procedure TMainForm.FormCloseQuery(Sender: TObject; var CanClose: Boolean);
var
  I: Integer;
  Tab: TFrameQueryTab;
  HasBusy: Boolean;
begin
  HasBusy := False;
  for I := 0 to pcWorkspace.PageCount - 1 do
  begin
    if (pcWorkspace.Pages[I].ControlCount > 0) and
       (pcWorkspace.Pages[I].Controls[0] is TFrameQueryTab) then
    begin
      Tab := TFrameQueryTab(pcWorkspace.Pages[I].Controls[0]);
      if Tab.IsBusy then
      begin
        HasBusy := True;
        Break;
      end;
    end;
  end;

  if HasBusy then
  begin
    if MessageDlg(
         'Kueri Sedang Berjalan',
         'Masih ada kueri yang sedang dieksekusi. Batalkan semua dan keluar?',
         mtConfirmation, [mbYes, mbNo], 0
       ) <> mrYes then
    begin
      CanClose := False;
      Exit;
    end;

    for I := 0 to pcWorkspace.PageCount - 1 do
      if (pcWorkspace.Pages[I].ControlCount > 0) and
         (pcWorkspace.Pages[I].Controls[0] is TFrameQueryTab) then
        TFrameQueryTab(pcWorkspace.Pages[I].Controls[0]).CancelRunningQuery;
  end;

  CanClose := True;
end;

procedure TMainForm.FormDestroy(Sender: TObject);
begin
  FActiveConn := nil;
  if FExplorer <> nil then
    FExplorer.DisconnectAll;
  AudioMgr.Shutdown;
  WorkspaceStore.Close;
  AppConfig.Save;
end;

function TMainForm.GetActiveQueryTab: TFrameQueryTab;
var
  Page: TTabSheet;
begin
  Result := nil;
  Page := pcWorkspace.ActivePage;
  if (Page <> nil) and (Page.ControlCount > 0) and
     (Page.Controls[0] is TFrameQueryTab) then
    Result := TFrameQueryTab(Page.Controls[0]);
end;

function TMainForm.CreateQueryTab(const AConn: IDbConnection;
  const ATitle: string): TFrameQueryTab;
var
  Page: TTabSheet;
  TabTitle: string;
begin
  Inc(FTabCounter);
  if Trim(ATitle) <> '' then
    TabTitle := Trim(ATitle)
  else
    TabTitle := 'Kueri ' + IntToStr(FTabCounter);

  Page := TTabSheet.Create(pcWorkspace);
  Page.PageControl := pcWorkspace;
  Page.Caption := TabTitle;

  Result := TFrameQueryTab.Create(Page);
  Result.Name := 'FrameQueryTab_' + IntToStr(FTabCounter);
  Result.Parent := Page;
  Result.Align := alClient;
  Result.OnStatusChange := @OnQueryTabStatusChange;
  Result.AttachConnection(AConn);

  pcWorkspace.ActivePage := Page;
  UpdateActiveConnUI(AConn);
end;

procedure TMainForm.CloseQueryTab(ATab: TTabSheet);
var
  Frame: TFrameQueryTab;
begin
  if ATab = nil then
    Exit;

  if (ATab.ControlCount > 0) and (ATab.Controls[0] is TFrameQueryTab) then
  begin
    Frame := TFrameQueryTab(ATab.Controls[0]);
    if Frame.IsBusy then
      Frame.CancelRunningQuery;
  end;

  ATab.Free;

  Frame := GetActiveQueryTab;
  if Frame <> nil then
    UpdateActiveConnUI(Frame.Connection)
  else
    UpdateActiveConnUI(FExplorer.GetSelectedConnection);
end;

procedure TMainForm.UpdateActiveConnUI(const AConn: IDbConnection);
var
  Prof: TConnProfile;
  DbName: string;
begin
  FActiveConn := AConn;

  if (AConn = nil) or (not AConn.IsConnected) then
  begin
    Caption                := APP_NAME + ' ' + APP_VERSION;
    pnlEnvBadge.Color      := TColor(LightStyle.Palette.HeaderBg);
    pnlEnvBadge.Font.Color := TColor(LightStyle.Palette.TextSecondary);
    pnlEnvBadge.Caption    := 'Tidak ada koneksi aktif';
    sbMain.Panels[1].Text  := 'Koneksi: -';
    sbMain.Panels[2].Text  := 'Engine: -';
    Exit;
  end;

  Prof   := AConn.GetProfile;
  DbName := AConn.GetCurrentDatabase;

  Caption                := Format(APP_TITLE_FMT, [Prof.Name, DbName]);
  pnlEnvBadge.Color      := TColor(LightStyle.GetEnvBgColor(Prof.EnvType));
  pnlEnvBadge.Font.Color := TColor(LightStyle.GetEnvFgColor(Prof.EnvType));
  pnlEnvBadge.Caption    := Format('[%s] %s (%s)', [
    UpperCase(DbEnvToStr(Prof.EnvType)),
    Prof.Name,
    DbName
  ]);

  sbMain.Panels[1].Text := 'Koneksi: ' + Prof.Name;
  sbMain.Panels[2].Text := Format('%s | %s', [
    DbEngineToStr(Prof.Engine), AConn.GetServerVersion
  ]);
end;

procedure TMainForm.UpdateStatusText(const AText: string); inline;
begin
  sbMain.Panels[0].Text := AText;
end;

procedure TMainForm.OnExplorerConnectionChanged(Sender: TObject;
  const AConn: IDbConnection);
var
  Tab: TFrameQueryTab;
begin
  UpdateActiveConnUI(AConn);
  Tab := GetActiveQueryTab;
  if (Tab <> nil) and (Tab.Connection = nil) and (AConn <> nil) then
    Tab.AttachConnection(AConn);

  if AConn <> nil then
  begin
    FObjInfo.ShowConnectionInfo(AConn);
    UpdateStatusText('Terhubung ke ' + AConn.GetProfile.Name);
  end
  else
  begin
    FObjInfo.ClearInfo;
    UpdateStatusText('Koneksi terputus');
  end;
end;

procedure TMainForm.OnExplorerObjectSelected(Sender: TObject;
  const AConn: IDbConnection; const ASchema, AObjName: string;
  AKind: TExplorerNodeKind);
begin
  if AKind in [enkTable, enkView] then
    FObjInfo.ShowObject(AConn, ASchema, AObjName)
  else if AKind = enkConnection then
  begin
    if AConn <> nil then
      FObjInfo.ShowConnectionInfo(AConn)
    else
      FObjInfo.ClearInfo;
  end;
end;

procedure TMainForm.OnExplorerBrowseTable(Sender: TObject;
  const AConn: IDbConnection; const ASchema, AObjName: string;
  AKind: TExplorerNodeKind);
var
  Tab: TFrameQueryTab;
begin
  if (AConn = nil) or (not AConn.IsConnected) then
    Exit;

  Tab := CreateQueryTab(AConn, AObjName);
  Tab.BrowseTable(ASchema, AObjName);
end;

procedure TMainForm.OnExplorerNewQuery(Sender: TObject;
  const AConn: IDbConnection);
begin
  CreateQueryTab(AConn);
end;

procedure TMainForm.OnExplorerVisualQuery(Sender: TObject;
  const AConn: IDbConnection; const ASchema, AObjName: string;
  AKind: TExplorerNodeKind);
var
  Tab: TFrameQueryTab;
  TabTitle: string;
begin
  if (AConn = nil) or (not AConn.IsConnected) then
    Exit;

  Tab := GetActiveQueryTab;
  if (Tab <> nil) and Tab.VisualMode and
     (Tab.Connection <> nil) and
     SameText(Tab.Connection.GetProfile.Id, AConn.GetProfile.Id) then
  begin
    if Trim(AObjName) <> '' then
      Tab.OpenVisualDesignWithTable(ASchema, AObjName);
    Exit;
  end;

  if Trim(AObjName) <> '' then
    TabTitle := 'Visual: ' + Trim(AObjName)
  else
    TabTitle := 'Visual ' + IntToStr(FTabCounter + 1);

  Tab := CreateQueryTab(AConn, TabTitle);
  if Trim(AObjName) <> '' then
    Tab.OpenVisualDesignWithTable(ASchema, AObjName)
  else
    Tab.SetVisualMode(True);
end;

procedure TMainForm.OnExplorerTableSchemaChanged(Sender: TObject;
  const AConn: IDbConnection; const ASchema, AObjName: string;
  AKind: TExplorerNodeKind);
var
  I: Integer;
  Tab: TFrameQueryTab;
  ConnId: string;
begin
  if (AConn = nil) or (not AConn.IsConnected) then
    Exit;

  // Perbarui panel Object Inspector jika tabel masih ada (atau bersihkan bila baru di-DROP)
  try
    if Trim(AObjName) <> '' then
      FObjInfo.ShowObject(AConn, ASchema, AObjName)
    else
      FObjInfo.ShowConnectionInfo(AConn);
  except
    FObjInfo.ClearInfo;
  end;

  // Sinkronkan tab kueri yang sedang membuka tabel terkait agar konteks CRUD ikut terbarui
  ConnId := AConn.GetProfile.Id;
  for I := 0 to pcWorkspace.PageCount - 1 do
  begin
    if (pcWorkspace.Pages[I].ControlCount > 0) and
       (pcWorkspace.Pages[I].Controls[0] is TFrameQueryTab) then
    begin
      Tab := TFrameQueryTab(pcWorkspace.Pages[I].Controls[0]);
      if (Tab.Connection <> nil) and
         SameText(Tab.Connection.GetProfile.Id, ConnId) and
         SameText(Tab.BrowseSchema, ASchema) and
         SameText(Tab.BrowseTableName, AObjName) then
      begin
        Tab.RefreshTableContext(True);
      end;
    end;
  end;

  UpdateStatusText('Struktur tabel diperbarui: ' + AObjName);
end;

procedure TMainForm.OnQueryTabStatusChange(Sender: TObject;
  const AStatusText: string);
begin
  UpdateStatusText(AStatusText);
end;

procedure TMainForm.pcWorkspaceChange(Sender: TObject);
var
  Tab: TFrameQueryTab;
begin
  Tab := GetActiveQueryTab;
  if Tab <> nil then
    UpdateActiveConnUI(Tab.Connection)
  else
    UpdateActiveConnUI(nil);
end;

procedure TMainForm.miNewConnClick(Sender: TObject);
begin
  FExplorer.CreateNewConnection;
end;

procedure TMainForm.miNewQueryTabClick(Sender: TObject);
var
  Conn: IDbConnection;
begin
  Conn := FExplorer.GetSelectedConnection;
  if Conn = nil then
    Conn := FActiveConn;
  CreateQueryTab(Conn);
end;

procedure TMainForm.miCloseTabClick(Sender: TObject);
begin
  CloseQueryTab(pcWorkspace.ActivePage);
end;

procedure TMainForm.miExitClick(Sender: TObject);
begin
  Close;
end;

procedure TMainForm.miOptionsClick(Sender: TObject);
var
  I: Integer;
begin
  if TDlgOptions.ExecuteOptions(Self) then
  begin
    for I := 0 to pcWorkspace.PageCount - 1 do
      if (pcWorkspace.Pages[I].ControlCount > 0) and
         (pcWorkspace.Pages[I].Controls[0] is TFrameQueryTab) then
        TFrameQueryTab(pcWorkspace.Pages[I].Controls[0]).ApplyEditorConfig;
    UpdateStatusText('Pengaturan aplikasi diperbarui');
  end;
end;

procedure TMainForm.miQueryHistoryClick(Sender: TObject);
var
  Tab: TFrameQueryTab;
  Conn: IDbConnection;
  ConnId, SelectedSql: string;
begin
  Tab := GetActiveQueryTab;
  if Tab <> nil then
  begin
    Tab.OpenQueryHistory;
    Exit;
  end;

  Conn := FExplorer.GetSelectedConnection;
  if Conn = nil then
    Conn := FActiveConn;

  if Conn <> nil then
    ConnId := Conn.GetProfile.Id
  else
    ConnId := '';

  if TDlgQueryHistory.ExecuteSelectSql(Self, ConnId, SelectedSql) then
  begin
    Tab := CreateQueryTab(Conn);
    Tab.SetSqlText(SelectedSql, False);
  end;
end;

procedure TMainForm.miToggleExplorerClick(Sender: TObject);
begin
  pnlLeft.Visible := miToggleExplorer.Checked;
  splLeft.Visible := miToggleExplorer.Checked;
end;

procedure TMainForm.miToggleObjInfoClick(Sender: TObject);
begin
  pnlRight.Visible := miToggleObjInfo.Checked;
  splRight.Visible := miToggleObjInfo.Checked;
end;

procedure TMainForm.miVisualQueryClick(Sender: TObject);
var
  Tab: TFrameQueryTab;
  Conn: IDbConnection;
begin
  Tab := GetActiveQueryTab;
  if Tab <> nil then
  begin
    Tab.SetVisualMode(not Tab.VisualMode);
    Exit;
  end;

  Conn := FExplorer.GetSelectedConnection;
  if Conn = nil then
    Conn := FActiveConn;

  Tab := CreateQueryTab(Conn, 'Visual ' + IntToStr(FTabCounter + 1));
  Tab.SetVisualMode(True);
end;

procedure TMainForm.miRunQueryClick(Sender: TObject);
var
  Tab: TFrameQueryTab;
begin
  Tab := GetActiveQueryTab;
  if Tab <> nil then
    Tab.RunCurrentSql;
end;

procedure TMainForm.miRunScriptClick(Sender: TObject);
var
  Tab: TFrameQueryTab;
begin
  Tab := GetActiveQueryTab;
  if Tab <> nil then
    Tab.RunCurrentScript;
end;

procedure TMainForm.miCancelQueryClick(Sender: TObject);
var
  Tab: TFrameQueryTab;
begin
  Tab := GetActiveQueryTab;
  if Tab <> nil then
    Tab.CancelRunningQuery;
end;

procedure TMainForm.miAboutClick(Sender: TObject);
begin
  MessageDlg(
    'Tentang ' + APP_NAME,
    Format('%s %s' + LineEnding +
      '%s (Pure FPC / Win64)' + LineEnding +
      'Engine: SQLite, MySQL, MariaDB, PostgreSQL', [
        APP_NAME, APP_VERSION, APP_TAGLINE
      ]),
    mtInformation, [mbOK], 0
  );
end;

end.
