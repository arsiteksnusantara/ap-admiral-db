unit uFrameObjExplorer;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, Dialogs, ComCtrls, StdCtrls,
  ExtCtrls, Menus, Clipbrd, LCLType,
  uDbTypes, uDbInterfaces, uWorkspaceStore, uSchemaCache, uWinCredVault,
  uDrvFactory, uSafetyGuard, uDlgConnProps, uDlgProdConfirm,
  uDlgTableDesigner, uAudioManager, uWin32LightStyle;

type
  TExplorerNodeKind = (
    enkDummy,
    enkConnection,
    enkSchema,
    enkFolderTables,
    enkFolderViews,
    enkFolderFunctions,
    enkTable,
    enkView,
    enkFunction
  );

  PExplorerNodeData = ^TExplorerNodeData;
  TExplorerNodeData = record
    Kind: TExplorerNodeKind;
    ConnId: string;
    SchemaName: string;
    ObjectName: string;
    Loaded: Boolean;
  end;

  TActiveConnEntry = record
    ConnId: string;
    Profile: TConnProfile;
    Conn: IDbConnection;
  end;

  TExplorerConnEvent = procedure(Sender: TObject;
    const AConn: IDbConnection) of object;
  TExplorerObjectEvent = procedure(Sender: TObject; const AConn: IDbConnection;
    const ASchema, AObjName: string; AKind: TExplorerNodeKind) of object;

  // =========================================================================
  // PANEL OBJECT EXPLORER (LAZY-LOADING TREEVIEW + TABLE DESIGNER ACTIONS)
  // =========================================================================
  TFrameObjExplorer = class(TFrame)
    btnEditConn: TButton;
    btnNewConn: TButton;
    btnRefresh: TButton;
    edtFilter: TEdit;
    lblTitle: TLabel;
    miBrowseData: TMenuItem;
    miConnect: TMenuItem;
    miCopyName: TMenuItem;
    miDeleteConn: TMenuItem;
    miDesignTable: TMenuItem;
    miDisconnect: TMenuItem;
    miDropTable: TMenuItem;
    miEditConn: TMenuItem;
    miNewQuery: TMenuItem;
    miNewTable: TMenuItem;
    miRefreshNode: TMenuItem;
    miSep1: TMenuItem;
    miSep2: TMenuItem;
    miSep3: TMenuItem;
    miSepTable: TMenuItem;
    miVisualQuery: TMenuItem;
    pmExplorer: TPopupMenu;
    pnlFilter: TPanel;
    pnlHeader: TPanel;
    tvExplorer: TTreeView;
    procedure btnEditConnClick(Sender: TObject);
    procedure btnNewConnClick(Sender: TObject);
    procedure btnRefreshClick(Sender: TObject);
    procedure edtFilterChange(Sender: TObject);
    procedure miBrowseDataClick(Sender: TObject);
    procedure miConnectClick(Sender: TObject);
    procedure miCopyNameClick(Sender: TObject);
    procedure miDeleteConnClick(Sender: TObject);
    procedure miDesignTableClick(Sender: TObject);
    procedure miDisconnectClick(Sender: TObject);
    procedure miDropTableClick(Sender: TObject);
    procedure miNewQueryClick(Sender: TObject);
    procedure miNewTableClick(Sender: TObject);
    procedure miVisualQueryClick(Sender: TObject);
    procedure pmExplorerPopup(Sender: TObject);
    procedure tvExplorerDblClick(Sender: TObject);
    procedure tvExplorerExpanding(Sender: TObject; Node: TTreeNode;
      var AllowExpansion: Boolean);
    procedure tvExplorerKeyDown(Sender: TObject; var Key: Word;
      Shift: TShiftState);
    procedure tvExplorerSelectionChanged(Sender: TObject);
  private
    FActiveConns: array of TActiveConnEntry;
    FThemeApplied: Boolean;
    FOnConnectionChanged: TExplorerConnEvent;
    FOnObjectSelected: TExplorerObjectEvent;
    FOnBrowseTable: TExplorerObjectEvent;
    FOnNewQuery: TExplorerConnEvent;
    FOnVisualQuery: TExplorerObjectEvent;
    FOnTableSchemaChanged: TExplorerObjectEvent;

    function NewNodeData(AKind: TExplorerNodeKind; const AConnId: string;
      const ASchema: string = ''; const AObjName: string = ''): PExplorerNodeData; inline;
    procedure FreeNodeData(ANode: TTreeNode);
    procedure ClearSubTree(ANode: TTreeNode);
    procedure ClearAllNodes;
    procedure AddDummyChild(AParent: TTreeNode); inline;
    function GetNodeData(ANode: TTreeNode): PExplorerNodeData; inline;
    function FindRootConnNode(ANode: TTreeNode): TTreeNode;
    function FindTablesFolderNode(ANode: TTreeNode): TTreeNode;
    procedure RefreshTablesFolderForNode(ANode: TTreeNode; const AConn: IDbConnection;
      const ASelectTableName: string = '');

    function FindActiveConnIndex(const AConnId: string): Integer;
    function GetActiveConn(const AConnId: string): IDbConnection;
    procedure SetActiveConn(const AProfile: TConnProfile; const AConn: IDbConnection);
    procedure RemoveActiveConn(const AConnId: string);

    function ConnectNode(AConnNode: TTreeNode): Boolean;
    procedure DisconnectNode(AConnNode: TTreeNode);
    procedure PreloadDefaultSchemaCache(const AConnId: string;
      const AConn: IDbConnection; const ASchemas: TStringArray);
    procedure PopulateSchemas(AConnNode: TTreeNode; const AConn: IDbConnection);
    procedure PopulateSchemaFolders(ASchemaNode: TTreeNode; const AConnId, ASchema: string);
    procedure PopulateFolderItems(AFolderNode: TTreeNode; const AConn: IDbConnection);
    procedure UpdateConnNodeCaption(AConnNode: TTreeNode; const AProfile: TConnProfile;
      AConnected: Boolean);
    function MatchesFilter(const AText: string): Boolean; inline;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;

    procedure ApplyLightTheme;
    procedure LoadConnections;
    procedure DisconnectAll;
    function GetSelectedConnection: IDbConnection;
    function GetSelectedConnectionId: string;
    procedure CreateNewConnection;
    procedure EditSelectedConnection;
    procedure CreateNewTable;
    procedure DesignSelectedTable;
    procedure DropSelectedTable;

    property OnConnectionChanged: TExplorerConnEvent read FOnConnectionChanged write FOnConnectionChanged;
    property OnObjectSelected: TExplorerObjectEvent read FOnObjectSelected write FOnObjectSelected;
    property OnBrowseTable: TExplorerObjectEvent read FOnBrowseTable write FOnBrowseTable;
    property OnNewQuery: TExplorerConnEvent read FOnNewQuery write FOnNewQuery;
    property OnVisualQuery: TExplorerObjectEvent read FOnVisualQuery write FOnVisualQuery;
    property OnTableSchemaChanged: TExplorerObjectEvent read FOnTableSchemaChanged write FOnTableSchemaChanged;
  end;

implementation

{$R *.lfm}

{ TFrameObjExplorer }

constructor TFrameObjExplorer.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FActiveConns := nil;
  FThemeApplied := False;
end;

destructor TFrameObjExplorer.Destroy;
begin
  DisconnectAll;
  ClearAllNodes;
  inherited Destroy;
end;

procedure TFrameObjExplorer.ApplyLightTheme;
begin
  if FThemeApplied then
    Exit;
  if tvExplorer.HandleAllocated then
  begin
    LightStyle.StyleTreeView(tvExplorer.Handle, 22);
    FThemeApplied := True;
  end;
end;

function TFrameObjExplorer.NewNodeData(AKind: TExplorerNodeKind;
  const AConnId, ASchema, AObjName: string): PExplorerNodeData; inline;
begin
  New(Result);
  Result^.Kind       := AKind;
  Result^.ConnId     := AConnId;
  Result^.SchemaName := ASchema;
  Result^.ObjectName := AObjName;
  Result^.Loaded     := False;
end;

procedure TFrameObjExplorer.FreeNodeData(ANode: TTreeNode);
var
  Data: PExplorerNodeData;
begin
  if (ANode <> nil) and (ANode.Data <> nil) then
  begin
    Data := PExplorerNodeData(ANode.Data);
    ANode.Data := nil;
    Dispose(Data);
  end;
end;

procedure TFrameObjExplorer.ClearSubTree(ANode: TTreeNode);
var
  Child: TTreeNode;
begin
  if ANode = nil then
    Exit;

  Child := ANode.GetFirstChild;
  while Child <> nil do
  begin
    ClearSubTree(Child);
    FreeNodeData(Child);
    Child := Child.GetNextSibling;
  end;
  ANode.DeleteChildren;
end;

procedure TFrameObjExplorer.ClearAllNodes;
var
  I: Integer;
begin
  tvExplorer.BeginUpdate;
  try
    for I := 0 to tvExplorer.Items.Count - 1 do
      FreeNodeData(tvExplorer.Items[I]);
    tvExplorer.Items.Clear;
  finally
    tvExplorer.EndUpdate;
  end;
end;

procedure TFrameObjExplorer.AddDummyChild(AParent: TTreeNode); inline;
var
  Dummy: TTreeNode;
begin
  Dummy := tvExplorer.Items.AddChild(AParent, 'Memuat...');
  Dummy.Data := NewNodeData(enkDummy, '');
end;

function TFrameObjExplorer.GetNodeData(ANode: TTreeNode): PExplorerNodeData; inline;
begin
  if (ANode <> nil) and (ANode.Data <> nil) then
    Result := PExplorerNodeData(ANode.Data)
  else
    Result := nil;
end;

function TFrameObjExplorer.FindRootConnNode(ANode: TTreeNode): TTreeNode;
var
  Cur: TTreeNode;
  Data: PExplorerNodeData;
begin
  Result := nil;
  Cur := ANode;
  while Cur <> nil do
  begin
    Data := GetNodeData(Cur);
    if (Data <> nil) and (Data^.Kind = enkConnection) then
      Exit(Cur);
    Cur := Cur.Parent;
  end;
end;

function TFrameObjExplorer.FindTablesFolderNode(ANode: TTreeNode): TTreeNode;
var
  Data, ChildData: PExplorerNodeData;
  Child: TTreeNode;
begin
  Result := nil;
  Data := GetNodeData(ANode);
  if Data = nil then
    Exit;

  case Data^.Kind of
    enkFolderTables:
      Exit(ANode);
    enkTable:
      if (ANode.Parent <> nil) and (GetNodeData(ANode.Parent) <> nil) and
         (GetNodeData(ANode.Parent)^.Kind = enkFolderTables) then
        Exit(ANode.Parent);
    enkSchema:
      begin
        if not Data^.Loaded then
          PopulateSchemaFolders(ANode, Data^.ConnId, Data^.SchemaName);
        Child := ANode.GetFirstChild;
        while Child <> nil do
        begin
          ChildData := GetNodeData(Child);
          if (ChildData <> nil) and (ChildData^.Kind = enkFolderTables) then
            Exit(Child);
          Child := Child.GetNextSibling;
        end;
      end;
  end;
end;

procedure TFrameObjExplorer.RefreshTablesFolderForNode(ANode: TTreeNode;
  const AConn: IDbConnection; const ASelectTableName: string);
var
  FolderNode, Child: TTreeNode;
  ChildData: PExplorerNodeData;
begin
  if (ANode = nil) or (AConn = nil) or (not AConn.IsConnected) then
    Exit;

  FolderNode := FindTablesFolderNode(ANode);
  if FolderNode = nil then
    Exit;

  PopulateFolderItems(FolderNode, AConn);
  if FolderNode.Parent <> nil then
    FolderNode.Parent.Expand(False);
  FolderNode.Expand(False);

  if Trim(ASelectTableName) <> '' then
  begin
    Child := FolderNode.GetFirstChild;
    while Child <> nil do
    begin
      ChildData := GetNodeData(Child);
      if (ChildData <> nil) and (ChildData^.Kind = enkTable) and
         SameText(ChildData^.ObjectName, Trim(ASelectTableName)) then
      begin
        tvExplorer.Selected := Child;
        Child.MakeVisible;
        Break;
      end;
      Child := Child.GetNextSibling;
    end;
  end;
end;

function TFrameObjExplorer.FindActiveConnIndex(const AConnId: string): Integer;
var
  I: Integer;
begin
  for I := 0 to High(FActiveConns) do
    if SameText(FActiveConns[I].ConnId, AConnId) then
      Exit(I);
  Result := -1;
end;

function TFrameObjExplorer.GetActiveConn(const AConnId: string): IDbConnection;
var
  Idx: Integer;
begin
  Idx := FindActiveConnIndex(AConnId);
  if Idx >= 0 then
    Result := FActiveConns[Idx].Conn
  else
    Result := nil;
end;

procedure TFrameObjExplorer.SetActiveConn(const AProfile: TConnProfile;
  const AConn: IDbConnection);
var
  Idx, Len: Integer;
begin
  Idx := FindActiveConnIndex(AProfile.Id);
  if Idx >= 0 then
  begin
    FActiveConns[Idx].Profile := AProfile;
    FActiveConns[Idx].Conn := AConn;
    Exit;
  end;

  Len := Length(FActiveConns);
  SetLength(FActiveConns, Len + 1);
  FActiveConns[Len].ConnId  := AProfile.Id;
  FActiveConns[Len].Profile := AProfile;
  FActiveConns[Len].Conn    := AConn;
end;

procedure TFrameObjExplorer.RemoveActiveConn(const AConnId: string);
var
  Idx, LastIdx: Integer;
begin
  SchemaCache.ClearConnection(AConnId);

  Idx := FindActiveConnIndex(AConnId);
  if Idx < 0 then
    Exit;

  if FActiveConns[Idx].Conn <> nil then
  begin
    try
      FActiveConns[Idx].Conn.Disconnect;
    except
      // Abaikan error saat memutus koneksi
    end;
    FActiveConns[Idx].Conn := nil;
  end;

  LastIdx := High(FActiveConns);
  if Idx < LastIdx then
    FActiveConns[Idx] := FActiveConns[LastIdx];
  SetLength(FActiveConns, LastIdx);
end;

procedure TFrameObjExplorer.UpdateConnNodeCaption(AConnNode: TTreeNode;
  const AProfile: TConnProfile; AConnected: Boolean);
var
  Prefix, EnvTag: string;
begin
  if AConnNode = nil then
    Exit;

  if AConnected then
    Prefix := '● '
  else
    Prefix := '○ ';

  if AProfile.EnvType = envProduction then
    EnvTag := ' [PROD]'
  else if AProfile.EnvType = envStaging then
    EnvTag := ' [STG]'
  else
    EnvTag := '';

  AConnNode.Text := Format('%s%s (%s)%s', [
    Prefix, AProfile.Name, DbEngineToStr(AProfile.Engine), EnvTag
  ]);
end;

function TFrameObjExplorer.MatchesFilter(const AText: string): Boolean; inline;
var
  Needle: string;
begin
  Needle := Trim(edtFilter.Text);
  if Needle = '' then
    Exit(True);
  Result := Pos(LowerCase(Needle), LowerCase(AText)) > 0;
end;

procedure TFrameObjExplorer.LoadConnections;
var
  Profiles: TConnProfileArray;
  I: Integer;
  Node: TTreeNode;
  IsConn: Boolean;
begin
  ApplyLightTheme;
  ClearAllNodes;

  Profiles := WorkspaceStore.ListConnections;

  tvExplorer.BeginUpdate;
  try
    for I := 0 to High(Profiles) do
    begin
      if (not MatchesFilter(Profiles[I].Name)) and
         (not MatchesFilter(Profiles[I].Database)) and
         (not MatchesFilter(DbEngineToStr(Profiles[I].Engine))) then
        Continue;

      IsConn := (GetActiveConn(Profiles[I].Id) <> nil);
      Node := tvExplorer.Items.Add(nil, '');
      Node.Data := NewNodeData(enkConnection, Profiles[I].Id);
      UpdateConnNodeCaption(Node, Profiles[I], IsConn);
      AddDummyChild(Node);
    end;
  finally
    tvExplorer.EndUpdate;
  end;

  btnEditConn.Enabled := (tvExplorer.Selected <> nil);
end;

procedure TFrameObjExplorer.DisconnectAll;
var
  I: Integer;
begin
  for I := 0 to High(FActiveConns) do
  begin
    if FActiveConns[I].Conn <> nil then
    begin
      try
        FActiveConns[I].Conn.Disconnect;
      except
      end;
      FActiveConns[I].Conn := nil;
    end;
  end;
  FActiveConns := nil;
  SchemaCache.ClearAll;
end;

function TFrameObjExplorer.GetSelectedConnection: IDbConnection;
var
  ConnId: string;
begin
  ConnId := GetSelectedConnectionId;
  if ConnId <> '' then
    Result := GetActiveConn(ConnId)
  else
    Result := nil;
end;

function TFrameObjExplorer.GetSelectedConnectionId: string;
var
  RootNode: TTreeNode;
  Data: PExplorerNodeData;
begin
  Result := '';
  RootNode := FindRootConnNode(tvExplorer.Selected);
  Data := GetNodeData(RootNode);
  if Data <> nil then
    Result := Data^.ConnId;
end;

function TFrameObjExplorer.ConnectNode(AConnNode: TTreeNode): Boolean;
var
  Data: PExplorerNodeData;
  Prof: TConnProfile;
  SavedPass: string;
  Conn: IDbConnection;
  PrevCursor: TCursor;
begin
  Result := False;
  Data := GetNodeData(AConnNode);
  if (Data = nil) or (Data^.Kind <> enkConnection) then
    Exit;

  Conn := GetActiveConn(Data^.ConnId);
  if (Conn <> nil) and Conn.IsConnected then
  begin
    if not Data^.Loaded then
      PopulateSchemas(AConnNode, Conn);
    Exit(True);
  end;

  if not WorkspaceStore.GetConnection(Data^.ConnId, Prof) then
    Exit;

  if (Prof.Engine <> deSQLite) and (Prof.TransientPassword = '') then
  begin
    if TWinCredVault.LoadDbPassword(Prof.Id, SavedPass) then
      Prof.TransientPassword := SavedPass;
  end;

  PrevCursor := Screen.Cursor;
  Screen.Cursor := crHourGlass;
  try
    try
      Conn := TDbDriverFactory.CreateAndConnect(Prof);
      SetActiveConn(Prof, Conn);
      UpdateConnNodeCaption(AConnNode, Prof, True);
      PopulateSchemas(AConnNode, Conn);
      AudioMgr.PlayQueryDone;
      Result := True;

      if Assigned(FOnConnectionChanged) then
        FOnConnectionChanged(Self, Conn);
    except
      on E: Exception do
      begin
        AudioMgr.PlayQueryError;
        MessageDlg('Koneksi Gagal', E.Message, mtError, [mbOK], 0);
      end;
    end;
  finally
    Screen.Cursor := PrevCursor;
  end;
end;

procedure TFrameObjExplorer.DisconnectNode(AConnNode: TTreeNode);
var
  Data: PExplorerNodeData;
  Prof: TConnProfile;
begin
  Data := GetNodeData(AConnNode);
  if (Data = nil) or (Data^.Kind <> enkConnection) then
    Exit;

  RemoveActiveConn(Data^.ConnId);
  Data^.Loaded := False;

  tvExplorer.BeginUpdate;
  try
    ClearSubTree(AConnNode);
    AddDummyChild(AConnNode);
    AConnNode.Collapse(False);
    if WorkspaceStore.GetConnection(Data^.ConnId, Prof) then
      UpdateConnNodeCaption(AConnNode, Prof, False);
  finally
    tvExplorer.EndUpdate;
  end;

  if Assigned(FOnConnectionChanged) then
    FOnConnectionChanged(Self, nil);
end;

procedure TFrameObjExplorer.PreloadDefaultSchemaCache(const AConnId: string;
  const AConn: IDbConnection; const ASchemas: TStringArray);
var
  Dialect: IDbDialect;
  Prof: TConnProfile;
  TargetSchema: string;
  Tables: TTableMetaArray;
  Views: TStringArray;
  I: Integer;
begin
  if (AConn = nil) or (not AConn.IsConnected) or (Length(ASchemas) = 0) then
    Exit;

  Prof := AConn.GetProfile;
  TargetSchema := ASchemas[0];
  if Trim(Prof.Schema) <> '' then
  begin
    for I := 0 to High(ASchemas) do
      if SameText(ASchemas[I], Prof.Schema) then
      begin
        TargetSchema := ASchemas[I];
        Break;
      end;
  end;

  try
    Dialect := TDbDriverFactory.GetDialect(AConn.GetEngineType);
    Tables := Dialect.ListTables(AConn, TargetSchema);
    SchemaCache.SetTableMetas(AConnId, TargetSchema, Tables);
    Views := Dialect.ListViews(AConn, TargetSchema);
    SchemaCache.SetTables(AConnId, TargetSchema, Views, True);
  except
    // Kegagalan preload cache tidak boleh mengganggu koneksi utama
  end;
end;

procedure TFrameObjExplorer.PopulateSchemas(AConnNode: TTreeNode;
  const AConn: IDbConnection);
var
  Data: PExplorerNodeData;
  Dialect: IDbDialect;
  Schemas: TStringArray;
  I: Integer;
  SchemaNode: TTreeNode;
begin
  Data := GetNodeData(AConnNode);
  if (Data = nil) or (AConn = nil) or (not AConn.IsConnected) then
    Exit;

  Dialect := TDbDriverFactory.GetDialect(AConn.GetEngineType);
  Schemas := Dialect.ListSchemas(AConn);

  SchemaCache.SetSchemas(Data^.ConnId, Schemas);
  PreloadDefaultSchemaCache(Data^.ConnId, AConn, Schemas);

  tvExplorer.BeginUpdate;
  try
    ClearSubTree(AConnNode);
    for I := 0 to High(Schemas) do
    begin
      SchemaNode := tvExplorer.Items.AddChild(AConnNode, Schemas[I]);
      SchemaNode.Data := NewNodeData(enkSchema, Data^.ConnId, Schemas[I]);
      AddDummyChild(SchemaNode);
    end;
    Data^.Loaded := True;
  finally
    tvExplorer.EndUpdate;
  end;
end;

procedure TFrameObjExplorer.PopulateSchemaFolders(ASchemaNode: TTreeNode;
  const AConnId, ASchema: string);
var
  Data: PExplorerNodeData;
  FolderNode: TTreeNode;
begin
  Data := GetNodeData(ASchemaNode);
  if Data = nil then
    Exit;

  tvExplorer.BeginUpdate;
  try
    ClearSubTree(ASchemaNode);

    FolderNode := tvExplorer.Items.AddChild(ASchemaNode, 'Tabel');
    FolderNode.Data := NewNodeData(enkFolderTables, AConnId, ASchema);
    AddDummyChild(FolderNode);

    FolderNode := tvExplorer.Items.AddChild(ASchemaNode, 'Views');
    FolderNode.Data := NewNodeData(enkFolderViews, AConnId, ASchema);
    AddDummyChild(FolderNode);

    FolderNode := tvExplorer.Items.AddChild(ASchemaNode, 'Functions');
    FolderNode.Data := NewNodeData(enkFolderFunctions, AConnId, ASchema);
    AddDummyChild(FolderNode);

    Data^.Loaded := True;
  finally
    tvExplorer.EndUpdate;
  end;
end;

procedure TFrameObjExplorer.PopulateFolderItems(AFolderNode: TTreeNode;
  const AConn: IDbConnection);
var
  Data: PExplorerNodeData;
  Dialect: IDbDialect;
  Tables: TTableMetaArray;
  Names: TStringArray;
  I: Integer;
  ItemNode: TTreeNode;
begin
  Data := GetNodeData(AFolderNode);
  if (Data = nil) or (AConn = nil) or (not AConn.IsConnected) then
    Exit;

  Dialect := TDbDriverFactory.GetDialect(AConn.GetEngineType);

  tvExplorer.BeginUpdate;
  try
    ClearSubTree(AFolderNode);

    case Data^.Kind of
      enkFolderTables:
        begin
          Tables := Dialect.ListTables(AConn, Data^.SchemaName);
          SchemaCache.SetTableMetas(Data^.ConnId, Data^.SchemaName, Tables);
          for I := 0 to High(Tables) do
          begin
            if not MatchesFilter(Tables[I].Name) then
              Continue;
            ItemNode := tvExplorer.Items.AddChild(AFolderNode, Tables[I].Name);
            ItemNode.Data := NewNodeData(enkTable, Data^.ConnId, Data^.SchemaName, Tables[I].Name);
          end;
          AFolderNode.Text := Format('Tabel (%d)', [Length(Tables)]);
        end;

      enkFolderViews:
        begin
          Names := Dialect.ListViews(AConn, Data^.SchemaName);
          SchemaCache.SetTables(Data^.ConnId, Data^.SchemaName, Names, True);
          for I := 0 to High(Names) do
          begin
            if not MatchesFilter(Names[I]) then
              Continue;
            ItemNode := tvExplorer.Items.AddChild(AFolderNode, Names[I]);
            ItemNode.Data := NewNodeData(enkView, Data^.ConnId, Data^.SchemaName, Names[I]);
          end;
          AFolderNode.Text := Format('Views (%d)', [Length(Names)]);
        end;

      enkFolderFunctions:
        begin
          Names := Dialect.ListFunctions(AConn, Data^.SchemaName);
          SchemaCache.SetFunctions(Data^.ConnId, Data^.SchemaName, Names);
          for I := 0 to High(Names) do
          begin
            if not MatchesFilter(Names[I]) then
              Continue;
            ItemNode := tvExplorer.Items.AddChild(AFolderNode, Names[I]);
            ItemNode.Data := NewNodeData(enkFunction, Data^.ConnId, Data^.SchemaName, Names[I]);
          end;
          AFolderNode.Text := Format('Functions (%d)', [Length(Names)]);
        end;
    end;

    Data^.Loaded := True;
  finally
    tvExplorer.EndUpdate;
  end;
end;

procedure TFrameObjExplorer.tvExplorerExpanding(Sender: TObject;
  Node: TTreeNode; var AllowExpansion: Boolean);
var
  Data: PExplorerNodeData;
  Conn: IDbConnection;
begin
  Data := GetNodeData(Node);
  if Data = nil then
    Exit;

  if Data^.Loaded then
    Exit;

  case Data^.Kind of
    enkConnection:
      AllowExpansion := ConnectNode(Node);

    enkSchema:
      PopulateSchemaFolders(Node, Data^.ConnId, Data^.SchemaName);

    enkFolderTables, enkFolderViews, enkFolderFunctions:
      begin
        Conn := GetActiveConn(Data^.ConnId);
        if (Conn <> nil) and Conn.IsConnected then
        begin
          try
            PopulateFolderItems(Node, Conn);
          except
            on E: Exception do
            begin
              AllowExpansion := False;
              MessageDlg('Gagal Memuat Objek', E.Message, mtError, [mbOK], 0);
            end;
          end;
        end
        else
          AllowExpansion := False;
      end;
  end;
end;

procedure TFrameObjExplorer.tvExplorerSelectionChanged(Sender: TObject);
var
  Data: PExplorerNodeData;
  Conn: IDbConnection;
begin
  Data := GetNodeData(tvExplorer.Selected);
  btnEditConn.Enabled := (FindRootConnNode(tvExplorer.Selected) <> nil);

  if (Data = nil) or (not Assigned(FOnObjectSelected)) then
    Exit;

  Conn := GetActiveConn(Data^.ConnId);
  if Data^.Kind in [enkTable, enkView] then
    FOnObjectSelected(Self, Conn, Data^.SchemaName, Data^.ObjectName, Data^.Kind)
  else if Data^.Kind = enkConnection then
    FOnObjectSelected(Self, Conn, '', '', enkConnection);
end;

procedure TFrameObjExplorer.tvExplorerDblClick(Sender: TObject);
var
  Data: PExplorerNodeData;
  Conn: IDbConnection;
begin
  Data := GetNodeData(tvExplorer.Selected);
  if Data = nil then
    Exit;

  if Data^.Kind in [enkTable, enkView] then
  begin
    Conn := GetActiveConn(Data^.ConnId);
    if (Conn <> nil) and Conn.IsConnected and Assigned(FOnBrowseTable) then
      FOnBrowseTable(Self, Conn, Data^.SchemaName, Data^.ObjectName, Data^.Kind);
  end
  else if Data^.Kind = enkConnection then
  begin
    if not tvExplorer.Selected.Expanded then
      tvExplorer.Selected.Expand(False);
  end;
end;

procedure TFrameObjExplorer.tvExplorerKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if (Key = VK_F5) and (Shift = []) then
  begin
    Key := 0;
    btnRefreshClick(Sender);
  end
  else if (Key = VK_RETURN) and (Shift = []) then
  begin
    Key := 0;
    tvExplorerDblClick(Sender);
  end;
end;

procedure TFrameObjExplorer.pmExplorerPopup(Sender: TObject);
var
  Data: PExplorerNodeData;
  RootNode: TTreeNode;
  IsConnNode, IsConnected, IsDataObj, IsTableNode, IsSchemaContext: Boolean;
begin
  Data := GetNodeData(tvExplorer.Selected);
  RootNode := FindRootConnNode(tvExplorer.Selected);

  IsConnNode      := (Data <> nil) and (Data^.Kind = enkConnection);
  IsDataObj       := (Data <> nil) and (Data^.Kind in [enkTable, enkView]);
  IsTableNode     := (Data <> nil) and (Data^.Kind = enkTable);
  IsConnected     := (Data <> nil) and (GetActiveConn(Data^.ConnId) <> nil);
  IsSchemaContext := (Data <> nil) and (Data^.Kind in [enkSchema, enkFolderTables, enkTable]) and IsConnected;

  miConnect.Visible     := IsConnNode and (not IsConnected);
  miDisconnect.Visible  := IsConnNode and IsConnected;
  miBrowseData.Visible  := IsDataObj and IsConnected;
  miNewTable.Visible    := IsSchemaContext;
  miDesignTable.Visible := IsTableNode and IsConnected;
  miDropTable.Visible   := IsTableNode and IsConnected;
  miSepTable.Visible    := miNewTable.Visible or miDesignTable.Visible or miDropTable.Visible;
  miNewQuery.Enabled    := (RootNode <> nil) and IsConnected;
  miVisualQuery.Enabled := (RootNode <> nil) and IsConnected;
  if IsDataObj then
    miVisualQuery.Caption := 'Desain Kueri Visual (Tambah ke Kanvas)'
  else
    miVisualQuery.Caption := 'Desain Kueri Visual...';
  miCopyName.Enabled    := (Data <> nil) and (Data^.Kind <> enkDummy);
  miEditConn.Enabled    := (RootNode <> nil);
  miDeleteConn.Enabled  := (RootNode <> nil);
end;

procedure TFrameObjExplorer.miConnectClick(Sender: TObject);
var
  RootNode: TTreeNode;
begin
  RootNode := FindRootConnNode(tvExplorer.Selected);
  if (RootNode <> nil) and ConnectNode(RootNode) then
    RootNode.Expand(False);
end;

procedure TFrameObjExplorer.miDisconnectClick(Sender: TObject);
var
  RootNode: TTreeNode;
begin
  RootNode := FindRootConnNode(tvExplorer.Selected);
  if RootNode <> nil then
    DisconnectNode(RootNode);
end;

procedure TFrameObjExplorer.miBrowseDataClick(Sender: TObject);
begin
  tvExplorerDblClick(Sender);
end;

procedure TFrameObjExplorer.CreateNewTable;
var
  Node: TTreeNode;
  Data: PExplorerNodeData;
  Conn: IDbConnection;
  SchemaName, CreatedTable: string;
begin
  Node := tvExplorer.Selected;
  Data := GetNodeData(Node);
  if Data = nil then
    Exit;

  Conn := GetActiveConn(Data^.ConnId);
  if (Conn = nil) or (not Conn.IsConnected) then
    Exit;

  SchemaName := Data^.SchemaName;
  if TDlgTableDesigner.ExecuteCreate(Self, Conn, SchemaName, CreatedTable) then
  begin
    RefreshTablesFolderForNode(Node, Conn, CreatedTable);
    if Assigned(FOnTableSchemaChanged) then
      FOnTableSchemaChanged(Self, Conn, SchemaName, CreatedTable, enkTable);
  end;
end;

procedure TFrameObjExplorer.DesignSelectedTable;
var
  Node: TTreeNode;
  Data: PExplorerNodeData;
  Conn: IDbConnection;
  SchemaName, TableName, FinalTable: string;
begin
  Node := tvExplorer.Selected;
  Data := GetNodeData(Node);
  if (Data = nil) or (Data^.Kind <> enkTable) then
    Exit;

  Conn := GetActiveConn(Data^.ConnId);
  if (Conn = nil) or (not Conn.IsConnected) then
    Exit;

  SchemaName := Data^.SchemaName;
  TableName  := Data^.ObjectName;

  if TDlgTableDesigner.ExecuteAlter(Self, Conn, SchemaName, TableName, FinalTable) then
  begin
    RefreshTablesFolderForNode(Node, Conn, FinalTable);
    if Assigned(FOnTableSchemaChanged) then
      FOnTableSchemaChanged(Self, Conn, SchemaName, FinalTable, enkTable);
  end;
end;

procedure TFrameObjExplorer.DropSelectedTable;
var
  Node: TTreeNode;
  Data: PExplorerNodeData;
  Conn: IDbConnection;
  Dialect: IDbDialect;
  Prof: TConnProfile;
  SchemaName, TableName, TableRef, DropSql: string;
  SafetyRes: TSafetyCheckResult;
  Affected: Int64;
  Elapsed: Double;
  PrevCursor: TCursor;
begin
  Node := tvExplorer.Selected;
  Data := GetNodeData(Node);
  if (Data = nil) or (Data^.Kind <> enkTable) then
    Exit;

  Conn := GetActiveConn(Data^.ConnId);
  if (Conn = nil) or (not Conn.IsConnected) then
    Exit;

  SchemaName := Trim(Data^.SchemaName);
  TableName  := Trim(Data^.ObjectName);

  Dialect := TDbDriverFactory.GetDialect(Conn.GetEngineType);
  if SchemaName <> '' then
    TableRef := Dialect.QuoteIdent(SchemaName) + '.' + Dialect.QuoteIdent(TableName)
  else
    TableRef := Dialect.QuoteIdent(TableName);
  DropSql := 'DROP TABLE ' + TableRef + ';';

  Prof := Conn.GetProfile;
  SafetyRes := TSafetyGuard.CheckExecutionSafety(DropSql, Prof);
  if SafetyRes.RiskLevel <> srNone then
  begin
    if not TDlgProdConfirm.ExecuteConfirm(Self, Prof, DropSql, SafetyRes) then
      Exit;
  end
  else
  begin
    if MessageDlg(
         'Hapus Tabel',
         Format('Hapus tabel "%s" beserta seluruh datanya secara permanen?', [TableName]),
         mtWarning, [mbYes, mbNo], 0
       ) <> mrYes then
      Exit;
  end;

  PrevCursor := Screen.Cursor;
  Screen.Cursor := crHourGlass;
  try
    try
      Conn.ExecuteQuery(DropSql, Affected, Elapsed);
      AudioMgr.PlayQueryDone;
      RefreshTablesFolderForNode(Node, Conn, '');
      if Assigned(FOnTableSchemaChanged) then
        FOnTableSchemaChanged(Self, Conn, SchemaName, TableName, enkTable);
    except
      on E: Exception do
      begin
        AudioMgr.PlayQueryError;
        MessageDlg('Gagal Menghapus Tabel', E.Message, mtError, [mbOK], 0);
      end;
    end;
  finally
    Screen.Cursor := PrevCursor;
  end;
end;

procedure TFrameObjExplorer.miNewTableClick(Sender: TObject);
begin
  CreateNewTable;
end;

procedure TFrameObjExplorer.miDesignTableClick(Sender: TObject);
begin
  DesignSelectedTable;
end;

procedure TFrameObjExplorer.miDropTableClick(Sender: TObject);
begin
  DropSelectedTable;
end;

procedure TFrameObjExplorer.miNewQueryClick(Sender: TObject);
var
  Conn: IDbConnection;
begin
  Conn := GetSelectedConnection;
  if (Conn <> nil) and Conn.IsConnected and Assigned(FOnNewQuery) then
    FOnNewQuery(Self, Conn);
end;

procedure TFrameObjExplorer.miVisualQueryClick(Sender: TObject);
var
  Data: PExplorerNodeData;
  Conn: IDbConnection;
begin
  if not Assigned(FOnVisualQuery) then
    Exit;

  Data := GetNodeData(tvExplorer.Selected);
  if Data = nil then
    Exit;

  Conn := GetActiveConn(Data^.ConnId);
  if (Conn = nil) or (not Conn.IsConnected) then
    Exit;

  if Data^.Kind in [enkTable, enkView] then
    FOnVisualQuery(Self, Conn, Data^.SchemaName, Data^.ObjectName, Data^.Kind)
  else
    FOnVisualQuery(Self, Conn, Data^.SchemaName, '', Data^.Kind);
end;

procedure TFrameObjExplorer.miCopyNameClick(Sender: TObject);
var
  Data: PExplorerNodeData;
begin
  Data := GetNodeData(tvExplorer.Selected);
  if Data = nil then
    Exit;

  if Data^.ObjectName <> '' then
    Clipboard.AsText := Data^.ObjectName
  else if Data^.SchemaName <> '' then
    Clipboard.AsText := Data^.SchemaName
  else
    Clipboard.AsText := tvExplorer.Selected.Text;
end;

procedure TFrameObjExplorer.CreateNewConnection;
var
  Prof: TConnProfile;
  SavePass: Boolean;
  SshPass: string;
  NewGuid: TGuid;
begin
  Prof := Default(TConnProfile);
  Prof.Engine := deSQLite;
  Prof.EnvType := envDev;
  Prof.TimeoutSec := 60;
  Prof.SSLMode := 'prefer';

  if TDlgConnProps.ExecuteEdit(Self, Prof, SavePass, SshPass) then
  begin
    if Trim(Prof.Id) = '' then
    begin
      CreateGUID(NewGuid);
      Prof.Id := LowerCase(StringReplace(StringReplace(GUIDToString(NewGuid), '{', '', [rfReplaceAll]), '}', '', [rfReplaceAll]));
    end;

    if WorkspaceStore.SaveConnection(Prof) then
    begin
      if (Prof.Engine <> deSQLite) and SavePass and (Prof.TransientPassword <> '') then
        TWinCredVault.SaveDbPassword(Prof.Id, Prof.Username, Prof.TransientPassword);
      if Prof.Ssh.Enabled and Prof.Ssh.UsePassword and (SshPass <> '') then
        TWinCredVault.SaveSshPassword(Prof.Id, Prof.Ssh.Username, SshPass);

      LoadConnections;
    end;
  end;
end;

procedure TFrameObjExplorer.EditSelectedConnection;
var
  RootNode: TTreeNode;
  Data: PExplorerNodeData;
  Prof: TConnProfile;
  SavePass: Boolean;
  SshPass: string;
begin
  RootNode := FindRootConnNode(tvExplorer.Selected);
  Data := GetNodeData(RootNode);
  if Data = nil then
    Exit;

  if not WorkspaceStore.GetConnection(Data^.ConnId, Prof) then
    Exit;

  if TDlgConnProps.ExecuteEdit(Self, Prof, SavePass, SshPass) then
  begin
    WorkspaceStore.SaveConnection(Prof);
    UpdateConnNodeCaption(RootNode, Prof, GetActiveConn(Prof.Id) <> nil);
  end;
end;

procedure TFrameObjExplorer.btnNewConnClick(Sender: TObject);
begin
  CreateNewConnection;
end;

procedure TFrameObjExplorer.btnEditConnClick(Sender: TObject);
begin
  EditSelectedConnection;
end;

procedure TFrameObjExplorer.miDeleteConnClick(Sender: TObject);
var
  RootNode: TTreeNode;
  Data: PExplorerNodeData;
  Prof: TConnProfile;
begin
  RootNode := FindRootConnNode(tvExplorer.Selected);
  Data := GetNodeData(RootNode);
  if Data = nil then
    Exit;

  if not WorkspaceStore.GetConnection(Data^.ConnId, Prof) then
    Exit;

  if MessageDlg(
       'Hapus Koneksi',
       Format('Hapus profil koneksi "%s" dari workspace?', [Prof.Name]),
       mtConfirmation, [mbYes, mbNo], 0
     ) <> mrYes then
    Exit;

  RemoveActiveConn(Prof.Id);
  TWinCredVault.DeleteDbPassword(Prof.Id);
  TWinCredVault.DeleteSshPassword(Prof.Id);
  WorkspaceStore.DeleteConnection(Prof.Id);
  LoadConnections;
end;

procedure TFrameObjExplorer.btnRefreshClick(Sender: TObject);
var
  Node: TTreeNode;
  Data: PExplorerNodeData;
  Conn: IDbConnection;
begin
  Node := tvExplorer.Selected;
  Data := GetNodeData(Node);
  if Data = nil then
  begin
    LoadConnections;
    Exit;
  end;

  Conn := GetActiveConn(Data^.ConnId);
  case Data^.Kind of
    enkConnection:
      if (Conn <> nil) and Conn.IsConnected then
      begin
        PopulateSchemas(Node, Conn);
        Node.Expand(False);
      end
      else
        LoadConnections;

    enkSchema:
      begin
        PopulateSchemaFolders(Node, Data^.ConnId, Data^.SchemaName);
        Node.Expand(False);
      end;

    enkFolderTables, enkFolderViews, enkFolderFunctions:
      if (Conn <> nil) and Conn.IsConnected then
      begin
        PopulateFolderItems(Node, Conn);
        Node.Expand(False);
      end;
  else
    if (Node.Parent <> nil) and (Conn <> nil) and Conn.IsConnected then
      PopulateFolderItems(Node.Parent, Conn);
  end;
end;

procedure TFrameObjExplorer.edtFilterChange(Sender: TObject);
begin
  LoadConnections;
end;

end.
