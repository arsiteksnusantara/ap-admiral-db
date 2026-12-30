unit uDrvSqlite;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Windows,
  uAppConstants, uAppConfig, uDbTypes, uDbInterfaces,
  uPagedBuffer, uSqlTokenizer, uDialectBase, uLibSqlite3;

type
  // =========================================================================
  // 1. STREAMING ROW READER SQLITE3 (ZERO-COPY PER BARIS UNTUK EKSPOR CSV)
  // =========================================================================
  TSqliteRowStream = class(TInterfacedObject, IDbRowStream)
  private
    FDb: PSQLite3;
    FStmt: PSQLite3Stmt;
    FFieldCount: Integer;
    FFieldNames: TStringArray;
    FFieldTypes: array of TDbFieldType;
    FHasRow: Boolean;
    FEof: Boolean;
  public
    constructor Create(ADb: PSQLite3; AStmt: PSQLite3Stmt);
    destructor Destroy; override;

    function GetFieldCount: Integer;
    function GetFieldName(AIndex: Integer): string;
    function GetFieldType(AIndex: Integer): TDbFieldType;
    function NextRow: Boolean;
    function IsNull(ACol: Integer): Boolean;
    function GetString(ACol: Integer): string;
    function GetBytes(ACol: Integer): TBytes;
    procedure Close;
  end;

  // =========================================================================
  // 2. DRIVER KONEKSI SQLITE 3 NATIVE (PURE FPC, WIN64, CANCELLABLE)
  // =========================================================================
  TSqliteConnection = class(TInterfacedObject, IDbConnection)
  private
    FDb: PSQLite3;
    FProfile: TConnProfile;
    FResolvedPath: string;
    FConnected: Boolean;
    FLock: TRTLCriticalSection;
    FMessages: TStringArray;
    FQpcFreq: Int64;

    procedure EnsureConnected; inline;
    function ResolveDbFilePath(const AHostOrPath: string): string;
    function NowTicks: Int64; inline;
    function TicksToMs(AStartTicks: Int64): Double; inline;
    procedure PushMessage(const AMsg: string);
    procedure RaiseSqliteError(AResultCode: LongInt; const AContext: string = '');
    function PrepareStatement(const ASql: string): PSQLite3Stmt;
  public
    constructor Create;
    destructor Destroy; override;

    // Siklus hidup koneksi
    procedure Connect(const AProfile: TConnProfile);
    procedure Disconnect;
    function IsConnected: Boolean;
    function Ping: Boolean;

    // Informasi sesi & engine aktif
    function GetEngineType: TDbEngineType;
    function GetServerVersion: string;
    function GetCurrentDatabase: string;
    function GetProfile: TConnProfile;

    // Eksekusi SQL
    function ExecuteQuery(const ASql: string; out AAffectedRows: Int64;
      out AElapsedMs: Double): IDbResultSet;
    function ExecuteNonQuery(const ASql: string; out AElapsedMs: Double): Int64;
    function ExecuteScript(const ASql: string;
      AStopOnError: Boolean = True): TScriptExecutionReport;
    function OpenRowStream(const ASql: string): IDbRowStream;

    // Pembatalan kueri aman dari Main Thread
    procedure CancelCurrentQuery;

    // Kontrol transaksi manual
    procedure BeginTransaction;
    procedure CommitTransaction;
    procedure RollbackTransaction;
    function InTransaction: Boolean;

    function PopServerMessages: TStringArray;
  end;

implementation

{ TSqliteRowStream }

constructor TSqliteRowStream.Create(ADb: PSQLite3; AStmt: PSQLite3Stmt);
var
  I: Integer;
  PName, PDecl: PAnsiChar;
begin
  inherited Create;
  FDb := ADb;
  FStmt := AStmt;
  FHasRow := False;
  FEof := (FStmt = nil);

  if FStmt <> nil then
  begin
    FFieldCount := sqlite3_column_count(FStmt);
    if FFieldCount > 0 then
    begin
      SetLength(FFieldNames, FFieldCount);
      SetLength(FFieldTypes, FFieldCount);
      for I := 0 to FFieldCount - 1 do
      begin
        PName := sqlite3_column_name(FStmt, I);
        if PName <> nil then
          FFieldNames[I] := string(PName)
        else
          FFieldNames[I] := Format('col_%d', [I + 1]);

        PDecl := sqlite3_column_decltype(FStmt, I);
        if PDecl <> nil then
          FFieldTypes[I] := TBaseDialect.NormalizeFieldType(string(PDecl))
        else
          FFieldTypes[I] := ftString;
      end;
    end;
  end
  else
    FFieldCount := 0;
end;

destructor TSqliteRowStream.Destroy;
begin
  Close;
  inherited Destroy;
end;

function TSqliteRowStream.GetFieldCount: Integer;
begin
  Result := FFieldCount;
end;

function TSqliteRowStream.GetFieldName(AIndex: Integer): string;
begin
  if (AIndex >= 0) and (AIndex < FFieldCount) then
    Result := FFieldNames[AIndex]
  else
    Result := '';
end;

function TSqliteRowStream.GetFieldType(AIndex: Integer): TDbFieldType;
begin
  if (AIndex >= 0) and (AIndex < FFieldCount) then
    Result := FFieldTypes[AIndex]
  else
    Result := ftUnknown;
end;

function TSqliteRowStream.NextRow: Boolean;
var
  RC: LongInt;
  ErrMsg: string;
begin
  Result := False;
  if FEof or (FStmt = nil) then
    Exit;

  RC := sqlite3_step(FStmt);
  if RC = SQLITE_ROW then
  begin
    FHasRow := True;
    Exit(True);
  end;

  FHasRow := False;
  FEof := True;
  if RC <> SQLITE_DONE then
  begin
    if FDb <> nil then
      ErrMsg := string(sqlite3_errmsg(FDb))
    else
      ErrMsg := Format('SQLite step error (%d)', [RC]);
    raise EDbException.CreateDb(ErrMsg, RC);
  end;
end;

function TSqliteRowStream.IsNull(ACol: Integer): Boolean;
begin
  if (not FHasRow) or (FStmt = nil) or (ACol < 0) or (ACol >= FFieldCount) then
    Exit(True);
  Result := (sqlite3_column_type(FStmt, ACol) = SQLITE_NULL);
end;

function TSqliteRowStream.GetString(ACol: Integer): string;
var
  ColType, Len: LongInt;
  P: PAnsiChar;
begin
  Result := '';
  if (not FHasRow) or (FStmt = nil) or (ACol < 0) or (ACol >= FFieldCount) then
    Exit;

  ColType := sqlite3_column_type(FStmt, ACol);
  if ColType = SQLITE_NULL then
    Exit;

  if ColType = SQLITE_BLOB then
  begin
    Len := sqlite3_column_bytes(FStmt, ACol);
    Result := Format('<BLOB: %d B>', [Len]);
    Exit;
  end;

  P := sqlite3_column_text(FStmt, ACol);
  Len := sqlite3_column_bytes(FStmt, ACol);
  if (P <> nil) and (Len > 0) then
    SetString(Result, P, Len);
end;

function TSqliteRowStream.GetBytes(ACol: Integer): TBytes;
var
  Len: LongInt;
  P: Pointer;
begin
  Result := nil;
  if (not FHasRow) or (FStmt = nil) or (ACol < 0) or (ACol >= FFieldCount) then
    Exit;

  if sqlite3_column_type(FStmt, ACol) = SQLITE_NULL then
    Exit;

  P := sqlite3_column_blob(FStmt, ACol);
  Len := sqlite3_column_bytes(FStmt, ACol);
  if (P <> nil) and (Len > 0) then
  begin
    SetLength(Result, Len);
    Move(P^, Result[0], Len);
  end;
end;

procedure TSqliteRowStream.Close;
begin
  FHasRow := False;
  FEof := True;
  if (FStmt <> nil) and IsSqlite3Loaded then
    sqlite3_finalize(FStmt);
  FStmt := nil;
end;

{ TSqliteConnection }

constructor TSqliteConnection.Create;
begin
  inherited Create;
  InitCriticalSection(FLock);
  FDb := nil;
  FConnected := False;
  FResolvedPath := '';
  FMessages := nil;
  if not QueryPerformanceFrequency(FQpcFreq) then
    FQpcFreq := 1000;
end;

destructor TSqliteConnection.Destroy;
begin
  Disconnect;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

procedure TSqliteConnection.EnsureConnected; inline;
begin
  if (not FConnected) or (FDb = nil) then
    raise EDbException.CreateDb('Koneksi SQLite belum terhubung.');
end;

function TSqliteConnection.ResolveDbFilePath(const AHostOrPath: string): string;
var
  S: string;
begin
  S := Trim(AHostOrPath);
  if (S = '') or SameText(S, ':memory:') then
    Exit(':memory:');

  // Jika path relatif, arahkan relatif terhadap direktori executable (bin\)
  if (Length(S) >= 2) and ((S[2] = ':') or ((S[1] = '\') and (S[2] = '\'))) then
    Result := S
  else
    Result := ExpandFileName(GetAppBaseDir + S);
end;

function TSqliteConnection.NowTicks: Int64; inline;
begin
  QueryPerformanceCounter(Result);
end;

function TSqliteConnection.TicksToMs(AStartTicks: Int64): Double; inline;
var
  EndTicks: Int64;
begin
  QueryPerformanceCounter(EndTicks);
  if FQpcFreq > 0 then
    Result := ((EndTicks - AStartTicks) * 1000.0) / FQpcFreq
  else
    Result := 0.0;
end;

procedure TSqliteConnection.PushMessage(const AMsg: string);
var
  Len: SizeInt;
begin
  if AMsg = '' then
    Exit;
  EnterCriticalSection(FLock);
  try
    Len := Length(FMessages);
    SetLength(FMessages, Len + 1);
    FMessages[Len] := AMsg;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TSqliteConnection.RaiseSqliteError(AResultCode: LongInt;
  const AContext: string);
var
  Msg: string;
begin
  if (FDb <> nil) and IsSqlite3Loaded then
    Msg := string(sqlite3_errmsg(FDb))
  else
    Msg := Format('SQLite error code %d', [AResultCode]);

  if AContext <> '' then
    Msg := AContext + ': ' + Msg;

  raise EDbException.CreateDb(Msg, AResultCode);
end;

function TSqliteConnection.PrepareStatement(const ASql: string): PSQLite3Stmt;
var
  RC: LongInt;
begin
  Result := nil;
  RC := sqlite3_prepare_v2(FDb, PAnsiChar(ASql), Length(ASql), @Result, nil);
  if RC <> SQLITE_OK then
    RaiseSqliteError(RC);
end;

procedure TSqliteConnection.Connect(const AProfile: TConnProfile);
var
  TargetPath, DirPath: string;
  RC, TimeoutMs: LongInt;
  ErrPtr: PAnsiChar;
begin
  Disconnect;

  if not LoadSqlite3Library then
    raise EDbException.CreateDb('Gagal memuat sqlite3.dll: ' + GetSqlite3LastLoadError);

  TargetPath := ResolveDbFilePath(AProfile.Host);
  if TargetPath <> ':memory:' then
  begin
    DirPath := ExtractFilePath(TargetPath);
    if DirPath <> '' then
      ForceDirectories(DirPath);
  end;

  EnterCriticalSection(FLock);
  try
    RC := sqlite3_open_v2(
      PAnsiChar(TargetPath),
      @FDb,
      SQLITE_OPEN_READWRITE or SQLITE_OPEN_CREATE or SQLITE_OPEN_FULLMUTEX,
      nil
    );

    if RC <> SQLITE_OK then
    begin
      try
        RaiseSqliteError(RC, 'Gagal membuka database SQLite');
      finally
        if FDb <> nil then
        begin
          sqlite3_close_v2(FDb);
          FDb := nil;
        end;
      end;
    end;

    if AProfile.TimeoutSec > 0 then
      TimeoutMs := AProfile.TimeoutSec * 1000
    else
      TimeoutMs := 5000;
    sqlite3_busy_timeout(FDb, TimeoutMs);

    // Aktifkan integritas Foreign Key secara default
    ErrPtr := nil;
    if sqlite3_exec(FDb, 'PRAGMA foreign_keys = ON;', nil, nil, @ErrPtr) <> SQLITE_OK then
    begin
      if ErrPtr <> nil then
      begin
        PushMessage('PRAGMA foreign_keys warning: ' + string(ErrPtr));
        sqlite3_free(ErrPtr);
      end;
    end;

    FProfile := AProfile;
    FResolvedPath := TargetPath;
    FConnected := True;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TSqliteConnection.Disconnect;
begin
  EnterCriticalSection(FLock);
  try
    if (FDb <> nil) and IsSqlite3Loaded then
      sqlite3_close_v2(FDb);
    FDb := nil;
    FConnected := False;
    FResolvedPath := '';
    FMessages := nil;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TSqliteConnection.IsConnected: Boolean;
begin
  Result := FConnected and (FDb <> nil);
end;

function TSqliteConnection.Ping: Boolean;
var
  Stmt: PSQLite3Stmt;
begin
  Result := False;
  if not IsConnected then
    Exit;

  Stmt := nil;
  if sqlite3_prepare_v2(FDb, 'SELECT 1;', 9, @Stmt, nil) = SQLITE_OK then
  begin
    try
      Result := (sqlite3_step(Stmt) = SQLITE_ROW);
    finally
      sqlite3_finalize(Stmt);
    end;
  end;
end;

function TSqliteConnection.GetEngineType: TDbEngineType;
begin
  Result := deSQLite;
end;

function TSqliteConnection.GetServerVersion: string;
begin
  if IsSqlite3Loaded and Assigned(sqlite3_libversion) then
    Result := 'SQLite ' + string(sqlite3_libversion())
  else
    Result := 'SQLite';
end;

function TSqliteConnection.GetCurrentDatabase: string;
begin
  if Trim(FProfile.Database) <> '' then
    Result := Trim(FProfile.Database)
  else if FResolvedPath = ':memory:' then
    Result := ':memory:'
  else
    Result := ChangeFileExt(ExtractFileName(FResolvedPath), '');
end;

function TSqliteConnection.GetProfile: TConnProfile;
begin
  Result := FProfile;
end;

function TSqliteConnection.ExecuteQuery(const ASql: string;
  out AAffectedRows: Int64; out AElapsedMs: Double): IDbResultSet;
var
  StartTicks: Int64;
  Stmt: PSQLite3Stmt;
  ColCount, C: Integer;
  RC, ColType, ByteLen: LongInt;
  RS: TPagedResultSet;
  RowIdx: Int64;
  PName, PDecl, PText: PAnsiChar;
  PBlob: Pointer;
  RawType, ColName: string;
begin
  EnsureConnected;
  Result := nil;
  AAffectedRows := 0;
  AElapsedMs := 0.0;

  if Trim(ASql) = '' then
    Exit;

  StartTicks := NowTicks;
  Stmt := PrepareStatement(ASql);
  try
    if Stmt = nil then
    begin
      AElapsedMs := TicksToMs(StartTicks);
      Exit;
    end;

    ColCount := sqlite3_column_count(Stmt);
    if ColCount <= 0 then
    begin
      RC := sqlite3_step(Stmt);
      if (RC <> SQLITE_DONE) and (RC <> SQLITE_ROW) then
        RaiseSqliteError(RC);
      AAffectedRows := sqlite3_changes(FDb);
      AElapsedMs := TicksToMs(StartTicks);
      Exit;
    end;

    RS := TPagedResultSet.Create(
      AppConfig.Query.MaxBufferRows,
      AppConfig.Query.DefaultPageSize
    );
    Result := RS;
    RS.ReserveColumns(ColCount);

    for C := 0 to ColCount - 1 do
    begin
      PName := sqlite3_column_name(Stmt, C);
      if PName <> nil then
        ColName := string(PName)
      else
        ColName := Format('col_%d', [C + 1]);

      PDecl := sqlite3_column_decltype(Stmt, C);
      if PDecl <> nil then
        RawType := string(PDecl)
      else
        RawType := '';

      RS.SetColumn(C, ColName, RawType, TBaseDialect.NormalizeFieldType(RawType));
    end;

    while True do
    begin
      RC := sqlite3_step(Stmt);
      if RC = SQLITE_ROW then
      begin
        RowIdx := RS.AppendRow;
        if RowIdx < 0 then
          Break;

        for C := 0 to ColCount - 1 do
        begin
          ColType := sqlite3_column_type(Stmt, C);
          case ColType of
            SQLITE_NULL:
              RS.SetCellNull(RowIdx, C);
            SQLITE_BLOB:
              begin
                PBlob := sqlite3_column_blob(Stmt, C);
                ByteLen := sqlite3_column_bytes(Stmt, C);
                if (PBlob = nil) and (ByteLen = 0) then
                  RS.SetCellBytes(RowIdx, C, Pointer(1), 0)
                else
                  RS.SetCellBytes(RowIdx, C, PBlob, ByteLen);
              end;
          else
            PText := sqlite3_column_text(Stmt, C);
            ByteLen := sqlite3_column_bytes(Stmt, C);
            RS.SetCellPChar(RowIdx, C, PText, ByteLen);
          end;
        end;
      end
      else if RC = SQLITE_DONE then
        Break
      else
        RaiseSqliteError(RC);
    end;

    AAffectedRows := RS.GetRowCount;
    AElapsedMs := TicksToMs(StartTicks);
  finally
    if Stmt <> nil then
      sqlite3_finalize(Stmt);
  end;
end;

function TSqliteConnection.ExecuteNonQuery(const ASql: string;
  out AElapsedMs: Double): Int64;
var
  StartTicks: Int64;
  Stmt: PSQLite3Stmt;
  RC: LongInt;
begin
  EnsureConnected;
  Result := 0;
  AElapsedMs := 0.0;

  if Trim(ASql) = '' then
    Exit;

  StartTicks := NowTicks;
  Stmt := PrepareStatement(ASql);
  try
    if Stmt <> nil then
    begin
      repeat
        RC := sqlite3_step(Stmt);
      until RC <> SQLITE_ROW;

      if RC <> SQLITE_DONE then
        RaiseSqliteError(RC);

      Result := sqlite3_changes(FDb);
    end;
    AElapsedMs := TicksToMs(StartTicks);
  finally
    if Stmt <> nil then
      sqlite3_finalize(Stmt);
  end;
end;

function TSqliteConnection.ExecuteScript(const ASql: string;
  AStopOnError: Boolean): TScriptExecutionReport;
var
  Stmts: TStringArray;
  I, N: Integer;
  StartAll: Int64;
  StmtMs: Double;
  Preview: string;
begin
  EnsureConnected;
  Result := Default(TScriptExecutionReport);

  Stmts := TSqlTokenizer.SplitStatements(ASql, deSQLite);
  N := Length(Stmts);
  if N = 0 then
    Exit;

  Result.TotalStatements := N;
  SetLength(Result.Items, N);
  StartAll := NowTicks;

  for I := 0 to N - 1 do
  begin
    Preview := Trim(Stmts[I]);
    if Length(Preview) > 120 then
      Preview := Copy(Preview, 1, 120) + '...';

    Result.Items[I].StatementIndex := I + 1;
    Result.Items[I].SqlPreview := Preview;

    try
      Result.Items[I].AffectedRows := ExecuteNonQuery(Stmts[I], StmtMs);
      Result.Items[I].ElapsedMs := StmtMs;
      Result.Items[I].Success := True;
      Inc(Result.SucceededCount);
    except
      on E: Exception do
      begin
        Result.Items[I].Success := False;
        Result.Items[I].ErrorMessage := E.Message;
        Inc(Result.FailedCount);
        if AStopOnError then
        begin
          Result.AbortedOnError := True;
          SetLength(Result.Items, I + 1);
          Break;
        end;
      end;
    end;
  end;

  Result.TotalElapsedMs := TicksToMs(StartAll);
end;

function TSqliteConnection.OpenRowStream(const ASql: string): IDbRowStream;
var
  Stmt: PSQLite3Stmt;
begin
  EnsureConnected;
  Stmt := PrepareStatement(ASql);
  Result := TSqliteRowStream.Create(FDb, Stmt);
end;

procedure TSqliteConnection.CancelCurrentQuery;
begin
  EnterCriticalSection(FLock);
  try
    if (FDb <> nil) and IsSqlite3Loaded then
      sqlite3_interrupt(FDb);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TSqliteConnection.BeginTransaction;
var
  DummyMs: Double;
begin
  ExecuteNonQuery('BEGIN TRANSACTION;', DummyMs);
end;

procedure TSqliteConnection.CommitTransaction;
var
  DummyMs: Double;
begin
  ExecuteNonQuery('COMMIT;', DummyMs);
end;

procedure TSqliteConnection.RollbackTransaction;
var
  DummyMs: Double;
begin
  ExecuteNonQuery('ROLLBACK;', DummyMs);
end;

function TSqliteConnection.InTransaction: Boolean;
begin
  Result := IsConnected and (sqlite3_get_autocommit(FDb) = 0);
end;

function TSqliteConnection.PopServerMessages: TStringArray;
begin
  EnterCriticalSection(FLock);
  try
    Result := FMessages;
    FMessages := nil;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

end.
