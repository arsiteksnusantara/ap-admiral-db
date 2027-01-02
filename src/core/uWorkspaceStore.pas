unit uWorkspaceStore;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Windows,
  uAppConstants, uAppConfig, uDbTypes, uLibSqlite3, uWinCredVault;

type
  TSqlSnippet = record
    Id: Int64;
    Title: string;
    Engine: TDbEngineType;
    SqlText: string;
    CreatedAt: string;
  end;
  TSqlSnippetArray = array of TSqlSnippet;

  TTableFilterPreset = record
    Id: Int64;
    ConnectionId: string;
    SchemaName: string;
    TableName: string;
    PresetName: string;
    WhereClause: string;
    OrderByClause: string;
    CreatedAt: string;
    LastUsedAt: string;
  end;
  TTableFilterPresetArray = array of TTableFilterPreset;

  // =========================================================================
  // PENYIMPAN WORKSPACE LOKAL (SQLITE WAL) - PURE FPC, THREAD-SAFE
  // Menyimpan profil koneksi (tanpa password), virtual group, riwayat query,
  // SQL snippets, dan preset filter tabel pada bin/asset/data/workspace.db
  // =========================================================================
  TWorkspaceStore = class
  private
    FDb: PSQLite3;
    FDbPath: string;
    FLock: TRTLCriticalSection;
    FLastError: string;

    procedure ExecSqlRaw(const ASql: string);
    procedure InitSchema;
    function PrepareStmt(const ASql: string): PSQLite3Stmt;
    class procedure BindText(AStmt: PSQLite3Stmt; AIdx: Integer; const AVal: string); inline;
    class function ColText(AStmt: PSQLite3Stmt; ACol: Integer): string; inline;
    class function GenerateUuid: string;
    function ReadProfileFromStmt(AStmt: PSQLite3Stmt): TConnProfile;
    function ReadFilterPresetFromStmt(AStmt: PSQLite3Stmt): TTableFilterPreset; inline;
  public
    constructor Create(const ADbPath: string = '');
    destructor Destroy; override;

    function Open: Boolean; overload;
    function Open(const ADbPath: string): Boolean; overload;
    procedure Close;
    function IsOpen: Boolean; inline;

    // 1. Manajemen Profil Koneksi
    function SaveConnection(var AProfile: TConnProfile): Boolean;
    function DeleteConnection(const AConnId: string; ADeleteCredentials: Boolean = True): Boolean;
    function GetConnection(const AConnId: string; out AProfile: TConnProfile): Boolean;
    function ListConnections: TConnProfileArray;
    procedure TouchConnectionLastUsed(const AConnId: string);

    // 2. Manajemen Virtual Group (Object Explorer)
    function CreateVirtualGroup(const AConnId, AGroupName: string; ASortOrder: Integer = 0): Int64;
    function RenameVirtualGroup(AGroupId: Int64; const ANewName: string): Boolean;
    function DeleteVirtualGroup(AGroupId: Int64): Boolean;
    function ListVirtualGroups(const AConnId: string): TVirtualGroupArray;

    function AddVirtualGroupItem(AGroupId: Int64; const AObjName: string; AKind: TDbObjectKind): Boolean;
    function RemoveVirtualGroupItem(AGroupId: Int64; const AObjName: string; AKind: TDbObjectKind): Boolean;
    function ListVirtualGroupItems(AGroupId: Int64): TVirtualGroupItemArray;

    // 3. Riwayat Eksekusi Query
    function AddQueryHistory(const AItem: TQueryHistoryItem): Int64;
    // AStatusFilter: -1 = semua, 1 = sukses saja, 0 = gagal saja
    function ListQueryHistory(const AConnId: string = '';
      ALimit: Integer = MAX_QUERY_HISTORY_ITEMS;
      const ASearchFilter: string = '';
      AStatusFilter: Integer = -1): TQueryHistoryArray;
    function DeleteQueryHistoryItem(AId: Int64): Boolean;
    function GetQueryHistoryCount(const AConnId: string = ''): Int64;
    function PruneQueryHistory(AKeepLast: Integer = MAX_QUERY_HISTORY_ITEMS): Boolean;
    function ClearQueryHistory(const AConnId: string = ''): Boolean;

    // 4. SQL Snippets
    function SaveSnippet(var ASnippet: TSqlSnippet): Boolean;
    function DeleteSnippet(ASnippetId: Int64): Boolean;
    function ListSnippets: TSqlSnippetArray;

    // 5. Preset Filter & Sort per Tabel (Data Grid)
    function SaveTableFilterPreset(var APreset: TTableFilterPreset): Boolean;
    function DeleteTableFilterPreset(APresetId: Int64): Boolean;
    function GetTableFilterPreset(APresetId: Int64; out APreset: TTableFilterPreset): Boolean;
    function ListTableFilterPresets(const AConnId, ASchemaName,
      ATableName: string): TTableFilterPresetArray;
    procedure TouchTableFilterPresetLastUsed(APresetId: Int64);

    property DbPath: string read FDbPath;
    property LastError: string read FLastError;
  end;

// Akses singleton global
function WorkspaceStore: TWorkspaceStore;

implementation

var
  GWorkspaceStore: TWorkspaceStore = nil;

function WorkspaceStore: TWorkspaceStore;
begin
  if GWorkspaceStore = nil then
  begin
    GWorkspaceStore := TWorkspaceStore.Create(AppConfig.GetResolvedWorkspaceDbPath);
    GWorkspaceStore.Open;
  end;
  Result := GWorkspaceStore;
end;

{ TWorkspaceStore }

constructor TWorkspaceStore.Create(const ADbPath: string);
begin
  inherited Create;
  InitCriticalSection(FLock);
  FDb := nil;
  FLastError := '';

  if ADbPath <> '' then
    FDbPath := ADbPath
  else
    FDbPath := AppConfig.GetResolvedWorkspaceDbPath;
end;

destructor TWorkspaceStore.Destroy;
begin
  Close;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

class procedure TWorkspaceStore.BindText(AStmt: PSQLite3Stmt; AIdx: Integer;
  const AVal: string); inline;
begin
  sqlite3_bind_text(AStmt, AIdx, PAnsiChar(AVal), Length(AVal), SQLITE_TRANSIENT);
end;

class function TWorkspaceStore.ColText(AStmt: PSQLite3Stmt; ACol: Integer): string; inline;
var
  P: PAnsiChar;
  Len: LongInt;
begin
  P := sqlite3_column_text(AStmt, ACol);
  if P = nil then
    Exit('');
  Len := sqlite3_column_bytes(AStmt, ACol);
  if Len > 0 then
    SetString(Result, P, Len)
  else
    Result := '';
end;

class function TWorkspaceStore.GenerateUuid: string;
var
  G: TGUID;
  S: string;
begin
  if CreateGUID(G) = 0 then
  begin
    S := GUIDToString(G);
    if (Length(S) >= 2) and (S[1] = '{') and (S[Length(S)] = '}') then
      Result := LowerCase(Copy(S, 2, Length(S) - 2))
    else
      Result := LowerCase(S);
  end
  else
    Result := Format('conn-%x-%x', [GetTickCount64, Random(MaxInt)]);
end;

procedure TWorkspaceStore.ExecSqlRaw(const ASql: string);
var
  ErrPtr: PAnsiChar;
  RC: LongInt;
  ErrMsg: string;
begin
  ErrPtr := nil;
  RC := sqlite3_exec(FDb, PAnsiChar(ASql), nil, nil, @ErrPtr);
  if RC <> SQLITE_OK then
  begin
    if ErrPtr <> nil then
    begin
      ErrMsg := string(ErrPtr);
      sqlite3_free(ErrPtr);
    end
    else
      ErrMsg := string(sqlite3_errmsg(FDb));
    FLastError := ErrMsg;
    raise EDbException.CreateDb('Workspace DB error: ' + ErrMsg, RC);
  end;
end;

function TWorkspaceStore.PrepareStmt(const ASql: string): PSQLite3Stmt;
var
  RC: LongInt;
begin
  Result := nil;
  RC := sqlite3_prepare_v2(FDb, PAnsiChar(ASql), Length(ASql), @Result, nil);
  if RC <> SQLITE_OK then
  begin
    FLastError := string(sqlite3_errmsg(FDb));
    raise EDbException.CreateDb('Workspace prepare error: ' + FLastError, RC);
  end;
end;

procedure TWorkspaceStore.InitSchema;
const
  SQL_SCHEMA =
    'PRAGMA journal_mode = WAL;' +
    'PRAGMA synchronous = NORMAL;' +
    'PRAGMA foreign_keys = ON;' +

    'CREATE TABLE IF NOT EXISTS connections (' +
    '  id TEXT PRIMARY KEY,' +
    '  name TEXT NOT NULL,' +
    '  engine TEXT NOT NULL,' +
    '  env_type TEXT NOT NULL DEFAULT ''dev'',' +
    '  tab_color INTEGER NOT NULL DEFAULT 0,' +
    '  host TEXT NOT NULL DEFAULT '''',' +
    '  port INTEGER NOT NULL DEFAULT 0,' +
    '  database_name TEXT NOT NULL DEFAULT '''',' +
    '  schema_name TEXT NOT NULL DEFAULT '''',' +
    '  username TEXT NOT NULL DEFAULT '''',' +
    '  use_ssl INTEGER NOT NULL DEFAULT 0,' +
    '  ssl_mode TEXT NOT NULL DEFAULT '''',' +
    '  timeout_sec INTEGER NOT NULL DEFAULT 60,' +
    '  ssh_enabled INTEGER NOT NULL DEFAULT 0,' +
    '  ssh_host TEXT NOT NULL DEFAULT '''',' +
    '  ssh_port INTEGER NOT NULL DEFAULT 22,' +
    '  ssh_user TEXT NOT NULL DEFAULT '''',' +
    '  ssh_key_path TEXT NOT NULL DEFAULT '''',' +
    '  ssh_local_port INTEGER NOT NULL DEFAULT 0,' +
    '  ssh_use_pass INTEGER NOT NULL DEFAULT 0,' +
    '  notes TEXT NOT NULL DEFAULT '''',' +
    '  last_used_at TEXT NOT NULL DEFAULT (datetime(''now'',''localtime'')),' +
    '  created_at TEXT NOT NULL DEFAULT (datetime(''now'',''localtime''))' +
    ');' +

    'CREATE TABLE IF NOT EXISTS virtual_groups (' +
    '  id INTEGER PRIMARY KEY AUTOINCREMENT,' +
    '  connection_id TEXT NOT NULL,' +
    '  name TEXT NOT NULL,' +
    '  sort_order INTEGER NOT NULL DEFAULT 0,' +
    '  FOREIGN KEY (connection_id) REFERENCES connections(id) ON DELETE CASCADE' +
    ');' +
    'CREATE INDEX IF NOT EXISTS idx_vg_conn ON virtual_groups(connection_id, sort_order);' +

    'CREATE TABLE IF NOT EXISTS virtual_group_items (' +
    '  group_id INTEGER NOT NULL,' +
    '  object_name TEXT NOT NULL,' +
    '  object_kind INTEGER NOT NULL,' +
    '  PRIMARY KEY (group_id, object_name, object_kind),' +
    '  FOREIGN KEY (group_id) REFERENCES virtual_groups(id) ON DELETE CASCADE' +
    ');' +

    'CREATE TABLE IF NOT EXISTS query_history (' +
    '  id INTEGER PRIMARY KEY AUTOINCREMENT,' +
    '  connection_id TEXT NOT NULL,' +
    '  database_name TEXT NOT NULL DEFAULT '''',' +
    '  sql_text TEXT NOT NULL,' +
    '  executed_at TEXT NOT NULL DEFAULT (datetime(''now'',''localtime'')),' +
    '  elapsed_ms REAL NOT NULL DEFAULT 0,' +
    '  affected_rows INTEGER NOT NULL DEFAULT 0,' +
    '  success INTEGER NOT NULL DEFAULT 1,' +
    '  error_message TEXT NOT NULL DEFAULT ''''' +
    ');' +
    'CREATE INDEX IF NOT EXISTS idx_qh_conn_id ON query_history(connection_id, id DESC);' +

    'CREATE TABLE IF NOT EXISTS sql_snippets (' +
    '  id INTEGER PRIMARY KEY AUTOINCREMENT,' +
    '  title TEXT NOT NULL,' +
    '  engine TEXT NOT NULL DEFAULT ''sqlite'',' +
    '  sql_text TEXT NOT NULL,' +
    '  created_at TEXT NOT NULL DEFAULT (datetime(''now'',''localtime''))' +
    ');' +

    'CREATE TABLE IF NOT EXISTS table_filter_presets (' +
    '  id INTEGER PRIMARY KEY AUTOINCREMENT,' +
    '  connection_id TEXT NOT NULL,' +
    '  schema_name TEXT NOT NULL DEFAULT '''',' +
    '  table_name TEXT NOT NULL,' +
    '  preset_name TEXT NOT NULL,' +
    '  where_clause TEXT NOT NULL DEFAULT '''',' +
    '  order_by_clause TEXT NOT NULL DEFAULT '''',' +
    '  created_at TEXT NOT NULL DEFAULT (datetime(''now'',''localtime'')),' +
    '  last_used_at TEXT NOT NULL DEFAULT (datetime(''now'',''localtime'')),' +
    '  FOREIGN KEY (connection_id) REFERENCES connections(id) ON DELETE CASCADE,' +
    '  UNIQUE (connection_id, schema_name, table_name, preset_name)' +
    ');' +
    'CREATE INDEX IF NOT EXISTS idx_tfp_lookup ' +
    '  ON table_filter_presets(connection_id, schema_name, table_name, last_used_at DESC);';
begin
  ExecSqlRaw(SQL_SCHEMA);
end;

function TWorkspaceStore.Open: Boolean;
var
  DirPath: string;
  RC: LongInt;
begin
  EnterCriticalSection(FLock);
  try
    if FDb <> nil then
      Exit(True);

    Result := False;
    FLastError := '';

    if not LoadSqlite3Library then
    begin
      FLastError := GetSqlite3LastLoadError;
      Exit;
    end;

    DirPath := ExtractFilePath(FDbPath);
    if DirPath <> '' then
      ForceDirectories(DirPath);

    RC := sqlite3_open_v2(
      PAnsiChar(FDbPath),
      @FDb,
      SQLITE_OPEN_READWRITE or SQLITE_OPEN_CREATE or SQLITE_OPEN_FULLMUTEX,
      nil
    );

    if RC <> SQLITE_OK then
    begin
      if FDb <> nil then
      begin
        FLastError := string(sqlite3_errmsg(FDb));
        sqlite3_close_v2(FDb);
        FDb := nil;
      end
      else
        FLastError := Format('Gagal membuka workspace.db (kode %d).', [RC]);
      Exit;
    end;

    sqlite3_busy_timeout(FDb, 5000);
    try
      InitSchema;
      Result := True;
    except
      on E: Exception do
      begin
        FLastError := E.Message;
        Close;
        Result := False;
      end;
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TWorkspaceStore.Open(const ADbPath: string): Boolean;
begin
  EnterCriticalSection(FLock);
  try
    if (ADbPath <> '') and (not SameText(FDbPath, ADbPath)) then
    begin
      Close;
      FDbPath := ADbPath;
    end;
    Result := Open;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TWorkspaceStore.Close;
begin
  EnterCriticalSection(FLock);
  try
    if (FDb <> nil) and IsSqlite3Loaded then
      sqlite3_close_v2(FDb);
    FDb := nil;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TWorkspaceStore.IsOpen: Boolean; inline;
begin
  Result := FDb <> nil;
end;

function TWorkspaceStore.ReadProfileFromStmt(AStmt: PSQLite3Stmt): TConnProfile;
begin
  Result := Default(TConnProfile);
  Result.Id                 := ColText(AStmt, 0);
  Result.Name               := ColText(AStmt, 1);
  Result.Engine             := StrToDbEngine(ColText(AStmt, 2));
  Result.EnvType            := StrToDbEnv(ColText(AStmt, 3));
  Result.TabColor           := Cardinal(sqlite3_column_int64(AStmt, 4));
  Result.Host               := ColText(AStmt, 5);
  Result.Port               := Word(sqlite3_column_int(AStmt, 6));
  Result.Database           := ColText(AStmt, 7);
  Result.Schema             := ColText(AStmt, 8);
  Result.Username           := ColText(AStmt, 9);
  Result.UseSSL             := sqlite3_column_int(AStmt, 10) <> 0;
  Result.SSLMode            := ColText(AStmt, 11);
  Result.TimeoutSec         := sqlite3_column_int(AStmt, 12);
  Result.Ssh.Enabled        := sqlite3_column_int(AStmt, 13) <> 0;
  Result.Ssh.Host           := ColText(AStmt, 14);
  Result.Ssh.Port           := Word(sqlite3_column_int(AStmt, 15));
  Result.Ssh.Username       := ColText(AStmt, 16);
  Result.Ssh.PrivateKeyPath := ColText(AStmt, 17);
  Result.Ssh.LocalBindPort  := Word(sqlite3_column_int(AStmt, 18));
  Result.Ssh.UsePassword    := sqlite3_column_int(AStmt, 19) <> 0;
  Result.Notes              := ColText(AStmt, 20);
end;

function TWorkspaceStore.ReadFilterPresetFromStmt(AStmt: PSQLite3Stmt): TTableFilterPreset; inline;
begin
  Result := Default(TTableFilterPreset);
  Result.Id            := sqlite3_column_int64(AStmt, 0);
  Result.ConnectionId  := ColText(AStmt, 1);
  Result.SchemaName    := ColText(AStmt, 2);
  Result.TableName     := ColText(AStmt, 3);
  Result.PresetName    := ColText(AStmt, 4);
  Result.WhereClause   := ColText(AStmt, 5);
  Result.OrderByClause := ColText(AStmt, 6);
  Result.CreatedAt     := ColText(AStmt, 7);
  Result.LastUsedAt    := ColText(AStmt, 8);
end;

function TWorkspaceStore.SaveConnection(var AProfile: TConnProfile): Boolean;
const
  SQL_UPSERT =
    'INSERT INTO connections (' +
    '  id, name, engine, env_type, tab_color, host, port, database_name, schema_name,' +
    '  username, use_ssl, ssl_mode, timeout_sec, ssh_enabled, ssh_host, ssh_port,' +
    '  ssh_user, ssh_key_path, ssh_local_port, ssh_use_pass, notes, last_used_at' +
    ') VALUES (' +
    '  ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, datetime(''now'',''localtime'')' +
    ') ON CONFLICT(id) DO UPDATE SET ' +
    '  name=excluded.name, engine=excluded.engine, env_type=excluded.env_type,' +
    '  tab_color=excluded.tab_color, host=excluded.host, port=excluded.port,' +
    '  database_name=excluded.database_name, schema_name=excluded.schema_name,' +
    '  username=excluded.username, use_ssl=excluded.use_ssl, ssl_mode=excluded.ssl_mode,' +
    '  timeout_sec=excluded.timeout_sec, ssh_enabled=excluded.ssh_enabled,' +
    '  ssh_host=excluded.ssh_host, ssh_port=excluded.ssh_port, ssh_user=excluded.ssh_user,' +
    '  ssh_key_path=excluded.ssh_key_path, ssh_local_port=excluded.ssh_local_port,' +
    '  ssh_use_pass=excluded.ssh_use_pass, notes=excluded.notes;';
var
  Stmt: PSQLite3Stmt;
  RC: LongInt;
begin
  Result := False;
  EnterCriticalSection(FLock);
  try
    if (FDb = nil) and (not Open) then
      Exit;

    if Trim(AProfile.Id) = '' then
      AProfile.Id := GenerateUuid;

    if AProfile.TabColor = 0 then
      AProfile.TabColor := GetDefaultColorForEnv(AProfile.EnvType);

    Stmt := PrepareStmt(SQL_UPSERT);
    try
      BindText(Stmt, 1, AProfile.Id);
      BindText(Stmt, 2, AProfile.Name);
      BindText(Stmt, 3, LowerCase(DbEngineToStr(AProfile.Engine)));
      BindText(Stmt, 4, DbEnvToStr(AProfile.EnvType));
      sqlite3_bind_int64(Stmt, 5, Int64(AProfile.TabColor));
      BindText(Stmt, 6, AProfile.Host);
      sqlite3_bind_int(Stmt, 7, AProfile.Port);
      BindText(Stmt, 8, AProfile.Database);
      BindText(Stmt, 9, AProfile.Schema);
      BindText(Stmt, 10, AProfile.Username);
      sqlite3_bind_int(Stmt, 11, Ord(AProfile.UseSSL));
      BindText(Stmt, 12, AProfile.SSLMode);
      sqlite3_bind_int(Stmt, 13, AProfile.TimeoutSec);
      sqlite3_bind_int(Stmt, 14, Ord(AProfile.Ssh.Enabled));
      BindText(Stmt, 15, AProfile.Ssh.Host);
      sqlite3_bind_int(Stmt, 16, AProfile.Ssh.Port);
      BindText(Stmt, 17, AProfile.Ssh.Username);
      BindText(Stmt, 18, AProfile.Ssh.PrivateKeyPath);
      sqlite3_bind_int(Stmt, 19, AProfile.Ssh.LocalBindPort);
      sqlite3_bind_int(Stmt, 20, Ord(AProfile.Ssh.UsePassword));
      BindText(Stmt, 21, AProfile.Notes);

      RC := sqlite3_step(Stmt);
      Result := (RC = SQLITE_DONE);
      if not Result then
        FLastError := string(sqlite3_errmsg(FDb));
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TWorkspaceStore.DeleteConnection(const AConnId: string;
  ADeleteCredentials: Boolean): Boolean;
const
  SQL_DEL = 'DELETE FROM connections WHERE id = ?;';
var
  Stmt: PSQLite3Stmt;
begin
  Result := False;
  if Trim(AConnId) = '' then
    Exit;

  EnterCriticalSection(FLock);
  try
    if (FDb = nil) and (not Open) then
      Exit;

    Stmt := PrepareStmt(SQL_DEL);
    try
      BindText(Stmt, 1, AConnId);
      Result := (sqlite3_step(Stmt) = SQLITE_DONE);
      if not Result then
        FLastError := string(sqlite3_errmsg(FDb));
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;

  if Result and ADeleteCredentials then
    TWinCredVault.DeleteAllForConnection(AConnId);
end;

function TWorkspaceStore.GetConnection(const AConnId: string;
  out AProfile: TConnProfile): Boolean;
const
  SQL_GET =
    'SELECT id, name, engine, env_type, tab_color, host, port, database_name, schema_name,' +
    ' username, use_ssl, ssl_mode, timeout_sec, ssh_enabled, ssh_host, ssh_port,' +
    ' ssh_user, ssh_key_path, ssh_local_port, ssh_use_pass, notes ' +
    'FROM connections WHERE id = ? LIMIT 1;';
var
  Stmt: PSQLite3Stmt;
begin
  Result := False;
  AProfile := Default(TConnProfile);
  if Trim(AConnId) = '' then
    Exit;

  EnterCriticalSection(FLock);
  try
    if (FDb = nil) and (not Open) then
      Exit;

    Stmt := PrepareStmt(SQL_GET);
    try
      BindText(Stmt, 1, AConnId);
      if sqlite3_step(Stmt) = SQLITE_ROW then
      begin
        AProfile := ReadProfileFromStmt(Stmt);
        Result := True;
      end;
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TWorkspaceStore.ListConnections: TConnProfileArray;
const
  SQL_LIST =
    'SELECT id, name, engine, env_type, tab_color, host, port, database_name, schema_name,' +
    ' username, use_ssl, ssl_mode, timeout_sec, ssh_enabled, ssh_host, ssh_port,' +
    ' ssh_user, ssh_key_path, ssh_local_port, ssh_use_pass, notes ' +
    'FROM connections ORDER BY name COLLATE NOCASE ASC;';
var
  Stmt: PSQLite3Stmt;
  Count, Cap: SizeInt;
begin
  Result := nil;
  EnterCriticalSection(FLock);
  try
    if (FDb = nil) and (not Open) then
      Exit;

    Count := 0;
    Cap := 0;
    Stmt := PrepareStmt(SQL_LIST);
    try
      while sqlite3_step(Stmt) = SQLITE_ROW do
      begin
        if Count >= Cap then
        begin
          if Cap = 0 then Cap := 8 else Cap := Cap * 2;
          SetLength(Result, Cap);
        end;
        Result[Count] := ReadProfileFromStmt(Stmt);
        Inc(Count);
      end;
      SetLength(Result, Count);
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TWorkspaceStore.TouchConnectionLastUsed(const AConnId: string);
const
  SQL_TOUCH = 'UPDATE connections SET last_used_at = datetime(''now'',''localtime'') WHERE id = ?;';
var
  Stmt: PSQLite3Stmt;
begin
  if Trim(AConnId) = '' then
    Exit;

  EnterCriticalSection(FLock);
  try
    if (FDb = nil) and (not Open) then
      Exit;

    Stmt := PrepareStmt(SQL_TOUCH);
    try
      BindText(Stmt, 1, AConnId);
      sqlite3_step(Stmt);
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TWorkspaceStore.CreateVirtualGroup(const AConnId, AGroupName: string;
  ASortOrder: Integer): Int64;
const
  SQL_INS = 'INSERT INTO virtual_groups (connection_id, name, sort_order) VALUES (?, ?, ?);';
var
  Stmt: PSQLite3Stmt;
begin
  Result := -1;
  EnterCriticalSection(FLock);
  try
    if (FDb = nil) and (not Open) then
      Exit;

    Stmt := PrepareStmt(SQL_INS);
    try
      BindText(Stmt, 1, AConnId);
      BindText(Stmt, 2, AGroupName);
      sqlite3_bind_int(Stmt, 3, ASortOrder);
      if sqlite3_step(Stmt) = SQLITE_DONE then
        Result := sqlite3_last_insert_rowid(FDb)
      else
        FLastError := string(sqlite3_errmsg(FDb));
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TWorkspaceStore.RenameVirtualGroup(AGroupId: Int64;
  const ANewName: string): Boolean;
const
  SQL_UPD = 'UPDATE virtual_groups SET name = ? WHERE id = ?;';
var
  Stmt: PSQLite3Stmt;
begin
  Result := False;
  EnterCriticalSection(FLock);
  try
    if (FDb = nil) and (not Open) then
      Exit;

    Stmt := PrepareStmt(SQL_UPD);
    try
      BindText(Stmt, 1, ANewName);
      sqlite3_bind_int64(Stmt, 2, AGroupId);
      Result := (sqlite3_step(Stmt) = SQLITE_DONE);
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TWorkspaceStore.DeleteVirtualGroup(AGroupId: Int64): Boolean;
const
  SQL_DEL = 'DELETE FROM virtual_groups WHERE id = ?;';
var
  Stmt: PSQLite3Stmt;
begin
  Result := False;
  EnterCriticalSection(FLock);
  try
    if (FDb = nil) and (not Open) then
      Exit;

    Stmt := PrepareStmt(SQL_DEL);
    try
      sqlite3_bind_int64(Stmt, 1, AGroupId);
      Result := (sqlite3_step(Stmt) = SQLITE_DONE);
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TWorkspaceStore.ListVirtualGroups(const AConnId: string): TVirtualGroupArray;
const
  SQL_LIST =
    'SELECT id, connection_id, name, sort_order FROM virtual_groups ' +
    'WHERE connection_id = ? ORDER BY sort_order ASC, name COLLATE NOCASE ASC;';
var
  Stmt: PSQLite3Stmt;
  Count, Cap: SizeInt;
begin
  Result := nil;
  EnterCriticalSection(FLock);
  try
    if (FDb = nil) and (not Open) then
      Exit;

    Count := 0;
    Cap := 0;
    Stmt := PrepareStmt(SQL_LIST);
    try
      BindText(Stmt, 1, AConnId);
      while sqlite3_step(Stmt) = SQLITE_ROW do
      begin
        if Count >= Cap then
        begin
          if Cap = 0 then Cap := 8 else Cap := Cap * 2;
          SetLength(Result, Cap);
        end;
        Result[Count].Id           := sqlite3_column_int64(Stmt, 0);
        Result[Count].ConnectionId := ColText(Stmt, 1);
        Result[Count].Name         := ColText(Stmt, 2);
        Result[Count].SortOrder    := sqlite3_column_int(Stmt, 3);
        Inc(Count);
      end;
      SetLength(Result, Count);
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TWorkspaceStore.AddVirtualGroupItem(AGroupId: Int64;
  const AObjName: string; AKind: TDbObjectKind): Boolean;
const
  SQL_INS =
    'INSERT OR IGNORE INTO virtual_group_items (group_id, object_name, object_kind) ' +
    'VALUES (?, ?, ?);';
var
  Stmt: PSQLite3Stmt;
begin
  Result := False;
  EnterCriticalSection(FLock);
  try
    if (FDb = nil) and (not Open) then
      Exit;

    Stmt := PrepareStmt(SQL_INS);
    try
      sqlite3_bind_int64(Stmt, 1, AGroupId);
      BindText(Stmt, 2, AObjName);
      sqlite3_bind_int(Stmt, 3, Ord(AKind));
      Result := (sqlite3_step(Stmt) = SQLITE_DONE);
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TWorkspaceStore.RemoveVirtualGroupItem(AGroupId: Int64;
  const AObjName: string; AKind: TDbObjectKind): Boolean;
const
  SQL_DEL =
    'DELETE FROM virtual_group_items ' +
    'WHERE group_id = ? AND object_name = ? AND object_kind = ?;';
var
  Stmt: PSQLite3Stmt;
begin
  Result := False;
  EnterCriticalSection(FLock);
  try
    if (FDb = nil) and (not Open) then
      Exit;

    Stmt := PrepareStmt(SQL_DEL);
    try
      sqlite3_bind_int64(Stmt, 1, AGroupId);
      BindText(Stmt, 2, AObjName);
      sqlite3_bind_int(Stmt, 3, Ord(AKind));
      Result := (sqlite3_step(Stmt) = SQLITE_DONE);
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TWorkspaceStore.ListVirtualGroupItems(AGroupId: Int64): TVirtualGroupItemArray;
const
  SQL_LIST =
    'SELECT group_id, object_name, object_kind FROM virtual_group_items ' +
    'WHERE group_id = ? ORDER BY object_kind ASC, object_name COLLATE NOCASE ASC;';
var
  Stmt: PSQLite3Stmt;
  Count, Cap, KindOrd: SizeInt;
begin
  Result := nil;
  EnterCriticalSection(FLock);
  try
    if (FDb = nil) and (not Open) then
      Exit;

    Count := 0;
    Cap := 0;
    Stmt := PrepareStmt(SQL_LIST);
    try
      sqlite3_bind_int64(Stmt, 1, AGroupId);
      while sqlite3_step(Stmt) = SQLITE_ROW do
      begin
        if Count >= Cap then
        begin
          if Cap = 0 then Cap := 8 else Cap := Cap * 2;
          SetLength(Result, Cap);
        end;
        Result[Count].GroupId    := sqlite3_column_int64(Stmt, 0);
        Result[Count].ObjectName := ColText(Stmt, 1);
        KindOrd := sqlite3_column_int(Stmt, 2);
        if (KindOrd >= Ord(Low(TDbObjectKind))) and (KindOrd <= Ord(High(TDbObjectKind))) then
          Result[Count].ObjectKind := TDbObjectKind(KindOrd)
        else
          Result[Count].ObjectKind := okTable;
        Inc(Count);
      end;
      SetLength(Result, Count);
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TWorkspaceStore.AddQueryHistory(const AItem: TQueryHistoryItem): Int64;
const
  SQL_INS =
    'INSERT INTO query_history (' +
    '  connection_id, database_name, sql_text, elapsed_ms, affected_rows, success, error_message' +
    ') VALUES (?, ?, ?, ?, ?, ?, ?);';
var
  Stmt: PSQLite3Stmt;
begin
  Result := -1;
  EnterCriticalSection(FLock);
  try
    if (FDb = nil) and (not Open) then
      Exit;

    Stmt := PrepareStmt(SQL_INS);
    try
      BindText(Stmt, 1, AItem.ConnectionId);
      BindText(Stmt, 2, AItem.DatabaseName);
      BindText(Stmt, 3, AItem.SqlText);
      sqlite3_bind_double(Stmt, 4, AItem.ElapsedMs);
      sqlite3_bind_int64(Stmt, 5, AItem.AffectedRows);
      sqlite3_bind_int(Stmt, 6, Ord(AItem.Success));
      BindText(Stmt, 7, AItem.ErrorMessage);

      if sqlite3_step(Stmt) = SQLITE_DONE then
        Result := sqlite3_last_insert_rowid(FDb)
      else
        FLastError := string(sqlite3_errmsg(FDb));
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TWorkspaceStore.ListQueryHistory(const AConnId: string; ALimit: Integer;
  const ASearchFilter: string; AStatusFilter: Integer): TQueryHistoryArray;
var
  Sql, LikePattern, CleanFilter: string;
  Stmt: PSQLite3Stmt;
  ParamIdx: Integer;
  Count, Cap: SizeInt;
begin
  Result := nil;
  if ALimit <= 0 then
    ALimit := MAX_QUERY_HISTORY_ITEMS;
  CleanFilter := Trim(ASearchFilter);

  EnterCriticalSection(FLock);
  try
    if (FDb = nil) and (not Open) then
      Exit;

    Sql :=
      'SELECT id, connection_id, database_name, sql_text, executed_at,' +
      ' elapsed_ms, affected_rows, success, error_message FROM query_history WHERE 1=1';
    if AConnId <> '' then
      Sql := Sql + ' AND connection_id = ?';
    if CleanFilter <> '' then
      Sql := Sql + ' AND (sql_text LIKE ? OR database_name LIKE ? OR error_message LIKE ?)';
    if (AStatusFilter = 0) or (AStatusFilter = 1) then
      Sql := Sql + ' AND success = ?';
    Sql := Sql + ' ORDER BY id DESC LIMIT ?;';

    Count := 0;
    Cap := 0;
    Stmt := PrepareStmt(Sql);
    try
      ParamIdx := 1;
      if AConnId <> '' then
      begin
        BindText(Stmt, ParamIdx, AConnId);
        Inc(ParamIdx);
      end;
      if CleanFilter <> '' then
      begin
        LikePattern := '%' + CleanFilter + '%';
        BindText(Stmt, ParamIdx, LikePattern);
        Inc(ParamIdx);
        BindText(Stmt, ParamIdx, LikePattern);
        Inc(ParamIdx);
        BindText(Stmt, ParamIdx, LikePattern);
        Inc(ParamIdx);
      end;
      if (AStatusFilter = 0) or (AStatusFilter = 1) then
      begin
        sqlite3_bind_int(Stmt, ParamIdx, AStatusFilter);
        Inc(ParamIdx);
      end;
      sqlite3_bind_int(Stmt, ParamIdx, ALimit);

      while sqlite3_step(Stmt) = SQLITE_ROW do
      begin
        if Count >= Cap then
        begin
          if Cap = 0 then Cap := 16 else Cap := Cap * 2;
          SetLength(Result, Cap);
        end;
        Result[Count].Id           := sqlite3_column_int64(Stmt, 0);
        Result[Count].ConnectionId := ColText(Stmt, 1);
        Result[Count].DatabaseName := ColText(Stmt, 2);
        Result[Count].SqlText      := ColText(Stmt, 3);
        Result[Count].ExecutedAt   := ColText(Stmt, 4);
        Result[Count].ElapsedMs    := sqlite3_column_double(Stmt, 5);
        Result[Count].AffectedRows := sqlite3_column_int64(Stmt, 6);
        Result[Count].Success      := sqlite3_column_int(Stmt, 7) <> 0;
        Result[Count].ErrorMessage := ColText(Stmt, 8);
        Inc(Count);
      end;
      SetLength(Result, Count);
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TWorkspaceStore.DeleteQueryHistoryItem(AId: Int64): Boolean;
const
  SQL_DEL = 'DELETE FROM query_history WHERE id = ?;';
var
  Stmt: PSQLite3Stmt;
begin
  Result := False;
  if AId <= 0 then
    Exit;

  EnterCriticalSection(FLock);
  try
    if (FDb = nil) and (not Open) then
      Exit;

    Stmt := PrepareStmt(SQL_DEL);
    try
      sqlite3_bind_int64(Stmt, 1, AId);
      Result := (sqlite3_step(Stmt) = SQLITE_DONE);
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TWorkspaceStore.GetQueryHistoryCount(const AConnId: string): Int64;
var
  Stmt: PSQLite3Stmt;
begin
  Result := 0;
  EnterCriticalSection(FLock);
  try
    if (FDb = nil) and (not Open) then
      Exit;

    if AConnId = '' then
      Stmt := PrepareStmt('SELECT COUNT(*) FROM query_history;')
    else
    begin
      Stmt := PrepareStmt('SELECT COUNT(*) FROM query_history WHERE connection_id = ?;');
      BindText(Stmt, 1, AConnId);
    end;

    try
      if sqlite3_step(Stmt) = SQLITE_ROW then
        Result := sqlite3_column_int64(Stmt, 0);
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TWorkspaceStore.PruneQueryHistory(AKeepLast: Integer): Boolean;
const
  SQL_PRUNE =
    'DELETE FROM query_history WHERE id NOT IN (' +
    '  SELECT id FROM query_history ORDER BY id DESC LIMIT ?' +
    ');';
var
  Stmt: PSQLite3Stmt;
begin
  Result := False;
  if AKeepLast < 0 then
    AKeepLast := 0;

  EnterCriticalSection(FLock);
  try
    if (FDb = nil) and (not Open) then
      Exit;

    Stmt := PrepareStmt(SQL_PRUNE);
    try
      sqlite3_bind_int(Stmt, 1, AKeepLast);
      Result := (sqlite3_step(Stmt) = SQLITE_DONE);
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TWorkspaceStore.ClearQueryHistory(const AConnId: string): Boolean;
var
  Stmt: PSQLite3Stmt;
begin
  Result := False;
  EnterCriticalSection(FLock);
  try
    if (FDb = nil) and (not Open) then
      Exit;

    if AConnId = '' then
      Stmt := PrepareStmt('DELETE FROM query_history;')
    else
    begin
      Stmt := PrepareStmt('DELETE FROM query_history WHERE connection_id = ?;');
      BindText(Stmt, 1, AConnId);
    end;

    try
      Result := (sqlite3_step(Stmt) = SQLITE_DONE);
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TWorkspaceStore.SaveSnippet(var ASnippet: TSqlSnippet): Boolean;
const
  SQL_INS = 'INSERT INTO sql_snippets (title, engine, sql_text) VALUES (?, ?, ?);';
  SQL_UPD = 'UPDATE sql_snippets SET title = ?, engine = ?, sql_text = ? WHERE id = ?;';
var
  Stmt: PSQLite3Stmt;
begin
  Result := False;
  EnterCriticalSection(FLock);
  try
    if (FDb = nil) and (not Open) then
      Exit;

    if ASnippet.Id <= 0 then
    begin
      Stmt := PrepareStmt(SQL_INS);
      try
        BindText(Stmt, 1, ASnippet.Title);
        BindText(Stmt, 2, LowerCase(DbEngineToStr(ASnippet.Engine)));
        BindText(Stmt, 3, ASnippet.SqlText);
        if sqlite3_step(Stmt) = SQLITE_DONE then
        begin
          ASnippet.Id := sqlite3_last_insert_rowid(FDb);
          Result := True;
        end;
      finally
        sqlite3_finalize(Stmt);
      end;
    end
    else
    begin
      Stmt := PrepareStmt(SQL_UPD);
      try
        BindText(Stmt, 1, ASnippet.Title);
        BindText(Stmt, 2, LowerCase(DbEngineToStr(ASnippet.Engine)));
        BindText(Stmt, 3, ASnippet.SqlText);
        sqlite3_bind_int64(Stmt, 4, ASnippet.Id);
        Result := (sqlite3_step(Stmt) = SQLITE_DONE);
      finally
        sqlite3_finalize(Stmt);
      end;
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TWorkspaceStore.DeleteSnippet(ASnippetId: Int64): Boolean;
const
  SQL_DEL = 'DELETE FROM sql_snippets WHERE id = ?;';
var
  Stmt: PSQLite3Stmt;
begin
  Result := False;
  EnterCriticalSection(FLock);
  try
    if (FDb = nil) and (not Open) then
      Exit;

    Stmt := PrepareStmt(SQL_DEL);
    try
      sqlite3_bind_int64(Stmt, 1, ASnippetId);
      Result := (sqlite3_step(Stmt) = SQLITE_DONE);
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TWorkspaceStore.ListSnippets: TSqlSnippetArray;
const
  SQL_LIST =
    'SELECT id, title, engine, sql_text, created_at FROM sql_snippets ' +
    'ORDER BY title COLLATE NOCASE ASC;';
var
  Stmt: PSQLite3Stmt;
  Count, Cap: SizeInt;
begin
  Result := nil;
  EnterCriticalSection(FLock);
  try
    if (FDb = nil) and (not Open) then
      Exit;

    Count := 0;
    Cap := 0;
    Stmt := PrepareStmt(SQL_LIST);
    try
      while sqlite3_step(Stmt) = SQLITE_ROW do
      begin
        if Count >= Cap then
        begin
          if Cap = 0 then Cap := 8 else Cap := Cap * 2;
          SetLength(Result, Cap);
        end;
        Result[Count].Id        := sqlite3_column_int64(Stmt, 0);
        Result[Count].Title     := ColText(Stmt, 1);
        Result[Count].Engine    := StrToDbEngine(ColText(Stmt, 2));
        Result[Count].SqlText   := ColText(Stmt, 3);
        Result[Count].CreatedAt := ColText(Stmt, 4);
        Inc(Count);
      end;
      SetLength(Result, Count);
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TWorkspaceStore.SaveTableFilterPreset(var APreset: TTableFilterPreset): Boolean;
const
  SQL_UPSERT =
    'INSERT INTO table_filter_presets (' +
    '  connection_id, schema_name, table_name, preset_name, where_clause, order_by_clause, last_used_at' +
    ') VALUES (?, ?, ?, ?, ?, ?, datetime(''now'',''localtime'')) ' +
    'ON CONFLICT(connection_id, schema_name, table_name, preset_name) DO UPDATE SET ' +
    '  where_clause = excluded.where_clause,' +
    '  order_by_clause = excluded.order_by_clause,' +
    '  last_used_at = datetime(''now'',''localtime'');';
  SQL_UPD_BY_ID =
    'UPDATE table_filter_presets SET ' +
    '  preset_name = ?, where_clause = ?, order_by_clause = ?, last_used_at = datetime(''now'',''localtime'') ' +
    'WHERE id = ?;';
  SQL_FIND_ID =
    'SELECT id FROM table_filter_presets ' +
    'WHERE connection_id = ? AND schema_name = ? AND table_name = ? AND preset_name = ? LIMIT 1;';
var
  Stmt: PSQLite3Stmt;
begin
  Result := False;
  APreset.ConnectionId  := Trim(APreset.ConnectionId);
  APreset.SchemaName    := Trim(APreset.SchemaName);
  APreset.TableName     := Trim(APreset.TableName);
  APreset.PresetName    := Trim(APreset.PresetName);
  APreset.WhereClause   := Trim(APreset.WhereClause);
  APreset.OrderByClause := Trim(APreset.OrderByClause);

  if (APreset.ConnectionId = '') or (APreset.TableName = '') or (APreset.PresetName = '') then
    Exit;

  EnterCriticalSection(FLock);
  try
    if (FDb = nil) and (not Open) then
      Exit;

    if APreset.Id > 0 then
    begin
      Stmt := PrepareStmt(SQL_UPD_BY_ID);
      try
        BindText(Stmt, 1, APreset.PresetName);
        BindText(Stmt, 2, APreset.WhereClause);
        BindText(Stmt, 3, APreset.OrderByClause);
        sqlite3_bind_int64(Stmt, 4, APreset.Id);
        Result := (sqlite3_step(Stmt) = SQLITE_DONE);
        if not Result then
          FLastError := string(sqlite3_errmsg(FDb));
      finally
        sqlite3_finalize(Stmt);
      end;
    end
    else
    begin
      Stmt := PrepareStmt(SQL_UPSERT);
      try
        BindText(Stmt, 1, APreset.ConnectionId);
        BindText(Stmt, 2, APreset.SchemaName);
        BindText(Stmt, 3, APreset.TableName);
        BindText(Stmt, 4, APreset.PresetName);
        BindText(Stmt, 5, APreset.WhereClause);
        BindText(Stmt, 6, APreset.OrderByClause);
        Result := (sqlite3_step(Stmt) = SQLITE_DONE);
        if not Result then
          FLastError := string(sqlite3_errmsg(FDb));
      finally
        sqlite3_finalize(Stmt);
      end;

      if Result then
      begin
        Stmt := PrepareStmt(SQL_FIND_ID);
        try
          BindText(Stmt, 1, APreset.ConnectionId);
          BindText(Stmt, 2, APreset.SchemaName);
          BindText(Stmt, 3, APreset.TableName);
          BindText(Stmt, 4, APreset.PresetName);
          if sqlite3_step(Stmt) = SQLITE_ROW then
            APreset.Id := sqlite3_column_int64(Stmt, 0)
          else
            APreset.Id := sqlite3_last_insert_rowid(FDb);
        finally
          sqlite3_finalize(Stmt);
        end;
      end;
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TWorkspaceStore.DeleteTableFilterPreset(APresetId: Int64): Boolean;
const
  SQL_DEL = 'DELETE FROM table_filter_presets WHERE id = ?;';
var
  Stmt: PSQLite3Stmt;
begin
  Result := False;
  if APresetId <= 0 then
    Exit;

  EnterCriticalSection(FLock);
  try
    if (FDb = nil) and (not Open) then
      Exit;

    Stmt := PrepareStmt(SQL_DEL);
    try
      sqlite3_bind_int64(Stmt, 1, APresetId);
      Result := (sqlite3_step(Stmt) = SQLITE_DONE);
      if not Result then
        FLastError := string(sqlite3_errmsg(FDb));
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TWorkspaceStore.GetTableFilterPreset(APresetId: Int64;
  out APreset: TTableFilterPreset): Boolean;
const
  SQL_GET =
    'SELECT id, connection_id, schema_name, table_name, preset_name,' +
    ' where_clause, order_by_clause, created_at, last_used_at ' +
    'FROM table_filter_presets WHERE id = ? LIMIT 1;';
var
  Stmt: PSQLite3Stmt;
begin
  Result := False;
  APreset := Default(TTableFilterPreset);
  if APresetId <= 0 then
    Exit;

  EnterCriticalSection(FLock);
  try
    if (FDb = nil) and (not Open) then
      Exit;

    Stmt := PrepareStmt(SQL_GET);
    try
      sqlite3_bind_int64(Stmt, 1, APresetId);
      if sqlite3_step(Stmt) = SQLITE_ROW then
      begin
        APreset := ReadFilterPresetFromStmt(Stmt);
        Result := True;
      end;
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TWorkspaceStore.ListTableFilterPresets(const AConnId, ASchemaName,
  ATableName: string): TTableFilterPresetArray;
const
  SQL_LIST =
    'SELECT id, connection_id, schema_name, table_name, preset_name,' +
    ' where_clause, order_by_clause, created_at, last_used_at ' +
    'FROM table_filter_presets ' +
    'WHERE connection_id = ? AND schema_name = ? AND table_name = ? ' +
    'ORDER BY last_used_at DESC, preset_name COLLATE NOCASE ASC;';
var
  Stmt: PSQLite3Stmt;
  Count, Cap: SizeInt;
begin
  Result := nil;
  if (Trim(AConnId) = '') or (Trim(ATableName) = '') then
    Exit;

  EnterCriticalSection(FLock);
  try
    if (FDb = nil) and (not Open) then
      Exit;

    Count := 0;
    Cap := 0;
    Stmt := PrepareStmt(SQL_LIST);
    try
      BindText(Stmt, 1, Trim(AConnId));
      BindText(Stmt, 2, Trim(ASchemaName));
      BindText(Stmt, 3, Trim(ATableName));
      while sqlite3_step(Stmt) = SQLITE_ROW do
      begin
        if Count >= Cap then
        begin
          if Cap = 0 then Cap := 8 else Cap := Cap * 2;
          SetLength(Result, Cap);
        end;
        Result[Count] := ReadFilterPresetFromStmt(Stmt);
        Inc(Count);
      end;
      SetLength(Result, Count);
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TWorkspaceStore.TouchTableFilterPresetLastUsed(APresetId: Int64);
const
  SQL_TOUCH =
    'UPDATE table_filter_presets SET last_used_at = datetime(''now'',''localtime'') WHERE id = ?;';
var
  Stmt: PSQLite3Stmt;
begin
  if APresetId <= 0 then
    Exit;

  EnterCriticalSection(FLock);
  try
    if (FDb = nil) and (not Open) then
      Exit;

    Stmt := PrepareStmt(SQL_TOUCH);
    try
      sqlite3_bind_int64(Stmt, 1, APresetId);
      sqlite3_step(Stmt);
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

finalization
  FreeAndNil(GWorkspaceStore);

end.
