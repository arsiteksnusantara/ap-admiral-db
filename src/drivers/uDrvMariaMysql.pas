unit uDrvMariaMysql;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Windows,
  uAppConstants, uAppConfig, uDbTypes, uDbInterfaces,
  uPagedBuffer, uSqlTokenizer, uSshTunnel, uLibMariaDb;

type
  // =========================================================================
  // 1. STREAMING ROW READER MYSQL/MARIADB (mysql_use_result, ZERO-BUFFER)
  // =========================================================================
  TMariaMysqlRowStream = class(TInterfacedObject, IDbRowStream)
  private
    FConn: PMYSQL;
    FRes: PMYSQL_RES;
    FFieldCount: Integer;
    FFieldNames: TStringArray;
    FFieldTypes: array of TDbFieldType;
    FCurrentRow: PMYSQL_ROW;
    FCurrentLengths: PMyULong;
    FEof: Boolean;
  public
    constructor Create(AConn: PMYSQL; ARes: PMYSQL_RES);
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
  // 2. DRIVER KONEKSI MYSQL & MARIADB NATIVE (LIBMARIADB.DLL, WIN64)
  // Mendukung SSH Tunnel, SSL/TLS, Streaming Result, dan Cancel (KILL QUERY)
  // =========================================================================
  TMariaMysqlConnection = class(TInterfacedObject, IDbConnection)
  private
    FConn: PMYSQL;
    FProfile: TConnProfile;
    FTunnel: TSshTunnel;
    FEffectiveHost: string;
    FEffectivePort: Word;
    FThreadId: TMyULong;
    FConnected: Boolean;
    FInTransaction: Boolean;
    FLock: TRTLCriticalSection;
    FMessages: TStringArray;
    FQpcFreq: Int64;

    procedure EnsureConnected; inline;
    function NowTicks: Int64; inline;
    function TicksToMs(AStartTicks: Int64): Double; inline;
    procedure PushMessage(const AMsg: string);
    procedure RaiseMysqlError(const AContext: string = '');
    procedure DrainPendingResults;
    procedure ApplyConnectionOptions(AMysql: PMYSQL; const AProfile: TConnProfile);
    class function MapMysqlFieldType(AField: PMYSQL_FIELD): TDbFieldType;
    class function MapMysqlRawTypeName(AField: PMYSQL_FIELD): string;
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

    // Pembatalan kueri aman dari Main Thread (KILL QUERY via auxiliary conn)
    procedure CancelCurrentQuery;

    // Kontrol transaksi manual
    procedure BeginTransaction;
    procedure CommitTransaction;
    procedure RollbackTransaction;
    function InTransaction: Boolean;

    function PopServerMessages: TStringArray;
  end;

implementation

const
  MYSQL_CHARSET_BINARY = 63;

{ TMariaMysqlRowStream }

constructor TMariaMysqlRowStream.Create(AConn: PMYSQL; ARes: PMYSQL_RES);
var
  I: Integer;
  Field: PMYSQL_FIELD;
begin
  inherited Create;
  FConn := AConn;
  FRes := ARes;
  FCurrentRow := nil;
  FCurrentLengths := nil;
  FEof := (FRes = nil);

  if FRes <> nil then
  begin
    FFieldCount := Integer(mysql_num_fields(FRes));
    if FFieldCount > 0 then
    begin
      SetLength(FFieldNames, FFieldCount);
      SetLength(FFieldTypes, FFieldCount);
      for I := 0 to FFieldCount - 1 do
      begin
        Field := mysql_fetch_field_direct(FRes, LongWord(I));
        if (Field <> nil) and (Field^.name <> nil) then
        begin
          if Field^.name_length > 0 then
            SetString(FFieldNames[I], Field^.name, Field^.name_length)
          else
            FFieldNames[I] := string(Field^.name);
          FFieldTypes[I] := TMariaMysqlConnection.MapMysqlFieldType(Field);
        end
        else
        begin
          FFieldNames[I] := Format('col_%d', [I + 1]);
          FFieldTypes[I] := ftString;
        end;
      end;
    end;
  end
  else
    FFieldCount := 0;
end;

destructor TMariaMysqlRowStream.Destroy;
begin
  Close;
  inherited Destroy;
end;

function TMariaMysqlRowStream.GetFieldCount: Integer;
begin
  Result := FFieldCount;
end;

function TMariaMysqlRowStream.GetFieldName(AIndex: Integer): string;
begin
  if (AIndex >= 0) and (AIndex < FFieldCount) then
    Result := FFieldNames[AIndex]
  else
    Result := '';
end;

function TMariaMysqlRowStream.GetFieldType(AIndex: Integer): TDbFieldType;
begin
  if (AIndex >= 0) and (AIndex < FFieldCount) then
    Result := FFieldTypes[AIndex]
  else
    Result := ftUnknown;
end;

function TMariaMysqlRowStream.NextRow: Boolean;
var
  ErrNo: LongWord;
begin
  Result := False;
  if FEof or (FRes = nil) then
    Exit;

  FCurrentRow := mysql_fetch_row(FRes);
  if FCurrentRow <> nil then
  begin
    FCurrentLengths := mysql_fetch_lengths(FRes);
    Exit(True);
  end;

  FCurrentLengths := nil;
  FEof := True;

  if FConn <> nil then
  begin
    ErrNo := mysql_errno(FConn);
    if ErrNo <> 0 then
      raise EDbException.CreateDb(
        string(mysql_error(FConn)),
        Integer(ErrNo),
        string(mysql_sqlstate(FConn))
      );
  end;
end;

function TMariaMysqlRowStream.IsNull(ACol: Integer): Boolean;
begin
  if (FCurrentRow = nil) or (ACol < 0) or (ACol >= FFieldCount) then
    Exit(True);
  Result := (FCurrentRow[ACol] = nil);
end;

function TMariaMysqlRowStream.GetString(ACol: Integer): string;
var
  PVal: PAnsiChar;
  Len: TMyULong;
begin
  Result := '';
  if (FCurrentRow = nil) or (ACol < 0) or (ACol >= FFieldCount) then
    Exit;

  PVal := FCurrentRow[ACol];
  if PVal = nil then
    Exit;

  if FCurrentLengths <> nil then
    Len := FCurrentLengths[ACol]
  else
    Len := StrLen(PVal);

  if FFieldTypes[ACol] = ftBlob then
    Result := Format('<BLOB: %u B>', [Len])
  else if Len > 0 then
    SetString(Result, PVal, Len);
end;

function TMariaMysqlRowStream.GetBytes(ACol: Integer): TBytes;
var
  PVal: PAnsiChar;
  Len: TMyULong;
begin
  Result := nil;
  if (FCurrentRow = nil) or (ACol < 0) or (ACol >= FFieldCount) then
    Exit;

  PVal := FCurrentRow[ACol];
  if PVal = nil then
    Exit;

  if FCurrentLengths <> nil then
    Len := FCurrentLengths[ACol]
  else
    Len := StrLen(PVal);

  if Len > 0 then
  begin
    SetLength(Result, Len);
    Move(PVal^, Result[0], Len);
  end;
end;

procedure TMariaMysqlRowStream.Close;
begin
  FCurrentRow := nil;
  FCurrentLengths := nil;
  if (FRes <> nil) and IsMariaDbLoaded then
  begin
    // Habiskan sisa baris agar koneksi tidak mengalami "Commands out of sync"
    if not FEof then
      while mysql_fetch_row(FRes) <> nil do ;
    mysql_free_result(FRes);
  end;
  FRes := nil;
  FEof := True;
end;

{ TMariaMysqlConnection }

constructor TMariaMysqlConnection.Create;
begin
  inherited Create;
  InitCriticalSection(FLock);
  FConn := nil;
  FTunnel := nil;
  FEffectiveHost := '';
  FEffectivePort := 0;
  FThreadId := 0;
  FConnected := False;
  FInTransaction := False;
  FMessages := nil;
  if not QueryPerformanceFrequency(FQpcFreq) then
    FQpcFreq := 1000;
end;

destructor TMariaMysqlConnection.Destroy;
begin
  Disconnect;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

procedure TMariaMysqlConnection.EnsureConnected; inline;
begin
  if (not FConnected) or (FConn = nil) then
    raise EDbException.CreateDb('Koneksi MySQL/MariaDB belum terhubung.');
end;

function TMariaMysqlConnection.NowTicks: Int64; inline;
begin
  QueryPerformanceCounter(Result);
end;

function TMariaMysqlConnection.TicksToMs(AStartTicks: Int64): Double; inline;
var
  EndTicks: Int64;
begin
  QueryPerformanceCounter(EndTicks);
  if FQpcFreq > 0 then
    Result := ((EndTicks - AStartTicks) * 1000.0) / FQpcFreq
  else
    Result := 0.0;
end;

procedure TMariaMysqlConnection.PushMessage(const AMsg: string);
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

procedure TMariaMysqlConnection.RaiseMysqlError(const AContext: string);
var
  ErrNo: LongWord;
  ErrMsg, SqlState: string;
begin
  ErrNo := 0;
  SqlState := '';
  if (FConn <> nil) and IsMariaDbLoaded then
  begin
    ErrNo := mysql_errno(FConn);
    ErrMsg := string(mysql_error(FConn));
    SqlState := string(mysql_sqlstate(FConn));
  end
  else
    ErrMsg := 'Kesalahan koneksi MySQL/MariaDB tidak diketahui.';

  if AContext <> '' then
    ErrMsg := AContext + ': ' + ErrMsg;

  raise EDbException.CreateDb(ErrMsg, Integer(ErrNo), SqlState);
end;

procedure TMariaMysqlConnection.DrainPendingResults;
var
  ExtraRes: PMYSQL_RES;
begin
  if (FConn = nil) or (not IsMariaDbLoaded) then
    Exit;

  while mysql_more_results(FConn) do
  begin
    if mysql_next_result(FConn) <> 0 then
      Break;
    ExtraRes := mysql_store_result(FConn);
    if ExtraRes <> nil then
      mysql_free_result(ExtraRes);
  end;
end;

procedure TMariaMysqlConnection.ApplyConnectionOptions(AMysql: PMYSQL;
  const AProfile: TConnProfile);
var
  TimeoutVal: LongWord;
  BoolVal: TMyBool;
  CharsetName: PAnsiChar;
begin
  if AProfile.TimeoutSec > 0 then
    TimeoutVal := LongWord(AProfile.TimeoutSec)
  else
    TimeoutVal := DEFAULT_QUERY_TIMEOUT_SEC;

  mysql_options(AMysql, MYSQL_OPT_CONNECT_TIMEOUT, @TimeoutVal);
  mysql_options(AMysql, MYSQL_OPT_READ_TIMEOUT, @TimeoutVal);
  mysql_options(AMysql, MYSQL_OPT_WRITE_TIMEOUT, @TimeoutVal);

  CharsetName := 'utf8mb4';
  mysql_options(AMysql, MYSQL_SET_CHARSET_NAME, CharsetName);

  if AProfile.UseSSL then
  begin
    BoolVal := True;
    mysql_options(AMysql, MYSQL_OPT_SSL_ENFORCE, @BoolVal);
    BoolVal := SameText(Trim(AProfile.SSLMode), 'verify-full') or
               SameText(Trim(AProfile.SSLMode), 'verify-ca');
    mysql_options(AMysql, MYSQL_OPT_SSL_VERIFY_SERVER_CERT, @BoolVal);
  end;
end;

class function TMariaMysqlConnection.MapMysqlFieldType(
  AField: PMYSQL_FIELD): TDbFieldType;
var
  IsBinary: Boolean;
begin
  if AField = nil then
    Exit(ftUnknown);

  IsBinary := (AField^.charsetnr = MYSQL_CHARSET_BINARY) or
              ((AField^.flags and MYSQL_BINARY_FLAG) <> 0);

  case AField^.field_type of
    MYSQL_TYPE_TINY:
      if AField^.length = 1 then
        Result := ftBoolean
      else
        Result := ftInteger;
    MYSQL_TYPE_SHORT, MYSQL_TYPE_LONG, MYSQL_TYPE_INT24, MYSQL_TYPE_YEAR:
      Result := ftInteger;
    MYSQL_TYPE_LONGLONG:
      Result := ftBigInt;
    MYSQL_TYPE_FLOAT, MYSQL_TYPE_DOUBLE:
      Result := ftFloat;
    MYSQL_TYPE_DECIMAL, MYSQL_TYPE_NEWDECIMAL:
      Result := ftDecimal;
    MYSQL_TYPE_BIT:
      Result := ftBoolean;
    MYSQL_TYPE_DATE, MYSQL_TYPE_NEWDATE:
      Result := ftDate;
    MYSQL_TYPE_TIME:
      Result := ftTime;
    MYSQL_TYPE_DATETIME, MYSQL_TYPE_TIMESTAMP:
      Result := ftDateTime;
    MYSQL_TYPE_JSON:
      Result := ftJson;
    MYSQL_TYPE_TINY_BLOB, MYSQL_TYPE_MEDIUM_BLOB,
    MYSQL_TYPE_LONG_BLOB, MYSQL_TYPE_BLOB, MYSQL_TYPE_GEOMETRY:
      if IsBinary then
        Result := ftBlob
      else
        Result := ftText;
    MYSQL_TYPE_VARCHAR, MYSQL_TYPE_VAR_STRING, MYSQL_TYPE_STRING,
    MYSQL_TYPE_ENUM, MYSQL_TYPE_SET:
      if IsBinary then
        Result := ftBlob
      else
        Result := ftString;
  else
    Result := ftString;
  end;
end;

class function TMariaMysqlConnection.MapMysqlRawTypeName(
  AField: PMYSQL_FIELD): string;
var
  IsBinary: Boolean;
begin
  if AField = nil then
    Exit('');

  IsBinary := (AField^.charsetnr = MYSQL_CHARSET_BINARY) or
              ((AField^.flags and MYSQL_BINARY_FLAG) <> 0);

  case AField^.field_type of
    MYSQL_TYPE_TINY:        Result := 'tinyint';
    MYSQL_TYPE_SHORT:       Result := 'smallint';
    MYSQL_TYPE_INT24:       Result := 'mediumint';
    MYSQL_TYPE_LONG:        Result := 'int';
    MYSQL_TYPE_LONGLONG:    Result := 'bigint';
    MYSQL_TYPE_FLOAT:       Result := 'float';
    MYSQL_TYPE_DOUBLE:      Result := 'double';
    MYSQL_TYPE_DECIMAL,
    MYSQL_TYPE_NEWDECIMAL:  Result := 'decimal';
    MYSQL_TYPE_BIT:         Result := 'bit';
    MYSQL_TYPE_DATE,
    MYSQL_TYPE_NEWDATE:     Result := 'date';
    MYSQL_TYPE_TIME:        Result := 'time';
    MYSQL_TYPE_DATETIME:    Result := 'datetime';
    MYSQL_TYPE_TIMESTAMP:   Result := 'timestamp';
    MYSQL_TYPE_YEAR:        Result := 'year';
    MYSQL_TYPE_JSON:        Result := 'json';
    MYSQL_TYPE_ENUM:        Result := 'enum';
    MYSQL_TYPE_SET:         Result := 'set';
    MYSQL_TYPE_TINY_BLOB:   if IsBinary then Result := 'tinyblob' else Result := 'tinytext';
    MYSQL_TYPE_BLOB:        if IsBinary then Result := 'blob' else Result := 'text';
    MYSQL_TYPE_MEDIUM_BLOB: if IsBinary then Result := 'mediumblob' else Result := 'mediumtext';
    MYSQL_TYPE_LONG_BLOB:   if IsBinary then Result := 'longblob' else Result := 'longtext';
    MYSQL_TYPE_GEOMETRY:    Result := 'geometry';
    MYSQL_TYPE_VARCHAR,
    MYSQL_TYPE_VAR_STRING:  if IsBinary then Result := 'varbinary' else Result := 'varchar';
    MYSQL_TYPE_STRING:      if IsBinary then Result := 'binary' else Result := 'char';
  else
    Result := 'varchar';
  end;
end;

procedure TMariaMysqlConnection.Connect(const AProfile: TConnProfile);
var
  TargetHost, DbName: string;
  TargetPort: Word;
  ClientFlags: TMyULong;
  Handle: PMYSQL;
  PDb: PAnsiChar;
begin
  Disconnect;

  if not LoadMariaDbLibrary then
    raise EDbException.CreateDb('Gagal memuat libmariadb.dll: ' + GetMariaDbLastLoadError);

  TargetHost := Trim(AProfile.Host);
  if TargetHost = '' then
    TargetHost := '127.0.0.1';

  TargetPort := AProfile.Port;
  if TargetPort = 0 then
    TargetPort := DEFAULT_PORT_MARIADB;

  // Aktifkan SSH Tunnel bila dikonfigurasi pada profil
  if AProfile.Ssh.Enabled then
  begin
    FTunnel := TSshTunnel.Create;
    if not FTunnel.Start(AProfile.Ssh, TargetHost, TargetPort) then
    begin
      try
        raise EDbException.CreateDb('SSH Tunnel gagal: ' + FTunnel.LastError);
      finally
        FreeAndNil(FTunnel);
      end;
    end;
    TargetHost := '127.0.0.1';
    TargetPort := FTunnel.LocalPort;
  end;

  Handle := mysql_init(nil);
  if Handle = nil then
  begin
    FreeAndNil(FTunnel);
    raise EDbException.CreateDb('Gagal mengalokasikan handle mysql_init.');
  end;

  ApplyConnectionOptions(Handle, AProfile);

  ClientFlags := CLIENT_MULTI_RESULTS or CLIENT_TRANSACTIONS;
  if AProfile.UseSSL then
    ClientFlags := ClientFlags or CLIENT_SSL;

  DbName := Trim(AProfile.Database);
  if DbName <> '' then
    PDb := PAnsiChar(DbName)
  else
    PDb := nil;

  if mysql_real_connect(
       Handle,
       PAnsiChar(TargetHost),
       PAnsiChar(AProfile.Username),
       PAnsiChar(AProfile.TransientPassword),
       PDb,
       LongWord(TargetPort),
       nil,
       ClientFlags
     ) = nil then
  begin
    EnterCriticalSection(FLock);
    FConn := Handle;
    LeaveCriticalSection(FLock);
    try
      RaiseMysqlError('Gagal terhubung ke MySQL/MariaDB');
    finally
      Disconnect;
    end;
  end;

  mysql_set_character_set(Handle, 'utf8mb4');

  EnterCriticalSection(FLock);
  try
    FConn := Handle;
    FProfile := AProfile;
    FEffectiveHost := TargetHost;
    FEffectivePort := TargetPort;
    FThreadId := mysql_thread_id(Handle);
    FInTransaction := False;
    FConnected := True;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TMariaMysqlConnection.Disconnect;
begin
  EnterCriticalSection(FLock);
  try
    if (FConn <> nil) and IsMariaDbLoaded then
      mysql_close(FConn);
    FConn := nil;
    FThreadId := 0;
    FConnected := False;
    FInTransaction := False;
    FEffectiveHost := '';
    FEffectivePort := 0;
    FMessages := nil;
  finally
    LeaveCriticalSection(FLock);
  end;

  if FTunnel <> nil then
  begin
    FTunnel.Stop;
    FreeAndNil(FTunnel);
  end;
end;

function TMariaMysqlConnection.IsConnected: Boolean;
begin
  Result := FConnected and (FConn <> nil);
end;

function TMariaMysqlConnection.Ping: Boolean;
begin
  Result := False;
  if not IsConnected then
    Exit;
  Result := (mysql_ping(FConn) = 0);
  if Result then
  begin
    EnterCriticalSection(FLock);
    FThreadId := mysql_thread_id(FConn);
    LeaveCriticalSection(FLock);
  end;
end;

function TMariaMysqlConnection.GetEngineType: TDbEngineType;
begin
  if FProfile.Engine in [deMySQL, deMariaDB] then
    Result := FProfile.Engine
  else
    Result := deMariaDB;
end;

function TMariaMysqlConnection.GetServerVersion: string;
var
  P: PAnsiChar;
begin
  if IsConnected then
  begin
    P := mysql_get_server_info(FConn);
    if P <> nil then
      Exit(string(P));
  end;
  Result := DbEngineToStr(GetEngineType);
end;

function TMariaMysqlConnection.GetCurrentDatabase: string;
begin
  Result := Trim(FProfile.Database);
end;

function TMariaMysqlConnection.GetProfile: TConnProfile;
begin
  Result := FProfile;
end;

function TMariaMysqlConnection.ExecuteQuery(const ASql: string;
  out AAffectedRows: Int64; out AElapsedMs: Double): IDbResultSet;
var
  StartTicks: Int64;
  Res: PMYSQL_RES;
  FieldCount, C: Integer;
  Field: PMYSQL_FIELD;
  FieldTypes: array of TDbFieldType;
  ColName, RawType: string;
  RS: TPagedResultSet;
  Row: PMYSQL_ROW;
  Lengths: PMyULong;
  RowIdx: Int64;
  AffectedRaw: TMyULongLong;
  WarnCount: LongWord;
begin
  EnsureConnected;
  Result := nil;
  AAffectedRows := 0;
  AElapsedMs := 0.0;

  if Trim(ASql) = '' then
    Exit;

  StartTicks := NowTicks;
  if mysql_real_query(FConn, PAnsiChar(ASql), TMyULong(Length(ASql))) <> 0 then
    RaiseMysqlError;

  FieldCount := Integer(mysql_field_count(FConn));
  if FieldCount <= 0 then
  begin
    AffectedRaw := mysql_affected_rows(FConn);
    if AffectedRaw <> MYSQL_COUNT_ERROR then
      AAffectedRows := Int64(AffectedRaw);
    DrainPendingResults;
    WarnCount := mysql_warning_count(FConn);
    if WarnCount > 0 then
      PushMessage(Format('Server melaporkan %u peringatan (SHOW WARNINGS).', [WarnCount]));
    AElapsedMs := TicksToMs(StartTicks);
    Exit;
  end;

  // Gunakan mysql_use_result agar tidak ada double-buffering di RAM
  Res := mysql_use_result(FConn);
  if Res = nil then
    RaiseMysqlError('Gagal mengambil result set');

  try
    RS := TPagedResultSet.Create(
      AppConfig.Query.MaxBufferRows,
      AppConfig.Query.DefaultPageSize
    );
    Result := RS;
    RS.ReserveColumns(FieldCount);
    SetLength(FieldTypes, FieldCount);

    for C := 0 to FieldCount - 1 do
    begin
      Field := mysql_fetch_field_direct(Res, LongWord(C));
      if (Field <> nil) and (Field^.name <> nil) then
      begin
        if Field^.name_length > 0 then
          SetString(ColName, Field^.name, Field^.name_length)
        else
          ColName := string(Field^.name);
        FieldTypes[C] := MapMysqlFieldType(Field);
        RawType := MapMysqlRawTypeName(Field);
      end
      else
      begin
        ColName := Format('col_%d', [C + 1]);
        FieldTypes[C] := ftString;
        RawType := '';
      end;
      RS.SetColumn(C, ColName, RawType, FieldTypes[C]);
    end;

    while True do
    begin
      Row := mysql_fetch_row(Res);
      if Row = nil then
        Break;

      RowIdx := RS.AppendRow;
      if RowIdx < 0 then
      begin
        // Batas MaxBufferRows tercapai: habiskan sisa stream agar protokol tetap sinkron
        while mysql_fetch_row(Res) <> nil do ;
        Break;
      end;

      Lengths := mysql_fetch_lengths(Res);
      for C := 0 to FieldCount - 1 do
      begin
        if Row[C] = nil then
          RS.SetCellNull(RowIdx, C)
        else if FieldTypes[C] = ftBlob then
        begin
          if Lengths <> nil then
            RS.SetCellBytes(RowIdx, C, Row[C], SizeInt(Lengths[C]))
          else
            RS.SetCellBytes(RowIdx, C, Row[C], StrLen(Row[C]));
        end
        else
        begin
          if Lengths <> nil then
            RS.SetCellPChar(RowIdx, C, Row[C], SizeInt(Lengths[C]))
          else
            RS.SetCellPChar(RowIdx, C, Row[C], StrLen(Row[C]));
        end;
      end;
    end;

    if mysql_errno(FConn) <> 0 then
      RaiseMysqlError;

    AAffectedRows := RS.getRowCount;
  finally
    mysql_free_result(Res);
    DrainPendingResults;
  end;

  WarnCount := mysql_warning_count(FConn);
  if WarnCount > 0 then
    PushMessage(Format('Server melaporkan %u peringatan (SHOW WARNINGS).', [WarnCount]));

  AElapsedMs := TicksToMs(StartTicks);
end;

function TMariaMysqlConnection.ExecuteNonQuery(const ASql: string;
  out AElapsedMs: Double): Int64;
var
  StartTicks: Int64;
  Res: PMYSQL_RES;
  AffectedRaw: TMyULongLong;
begin
  EnsureConnected;
  Result := 0;
  AElapsedMs := 0.0;

  if Trim(ASql) = '' then
    Exit;

  StartTicks := NowTicks;
  if mysql_real_query(FConn, PAnsiChar(ASql), TMyULong(Length(ASql))) <> 0 then
    RaiseMysqlError;

  if mysql_field_count(FConn) > 0 then
  begin
    Res := mysql_store_result(FConn);
    if Res <> nil then
    begin
      Result := Int64(mysql_num_rows(Res));
      mysql_free_result(Res);
    end;
  end
  else
  begin
    AffectedRaw := mysql_affected_rows(FConn);
    if AffectedRaw <> MYSQL_COUNT_ERROR then
      Result := Int64(AffectedRaw);
  end;

  DrainPendingResults;
  AElapsedMs := TicksToMs(StartTicks);
end;

function TMariaMysqlConnection.ExecuteScript(const ASql: string;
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

  Stmts := TSqlTokenizer.SplitStatements(ASql, GetEngineType);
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

function TMariaMysqlConnection.OpenRowStream(const ASql: string): IDbRowStream;
var
  Res: PMYSQL_RES;
begin
  EnsureConnected;
  if mysql_real_query(FConn, PAnsiChar(ASql), TMyULong(Length(ASql))) <> 0 then
    RaiseMysqlError;

  Res := mysql_use_result(FConn);
  if (Res = nil) and (mysql_field_count(FConn) > 0) then
    RaiseMysqlError('Gagal membuka stream result set');

  Result := TMariaMysqlRowStream.Create(FConn, Res);
end;

procedure TMariaMysqlConnection.CancelCurrentQuery;
var
  TargetId: TMyULong;
  TargetHost: string;
  TargetPort: Word;
  ProfileSnap: TConnProfile;
  AuxConn: PMYSQL;
  KillSql: string;
  ClientFlags: TMyULong;
  ShortTimeout: LongWord;
begin
  EnterCriticalSection(FLock);
  try
    if (not FConnected) or (FThreadId = 0) then
      Exit;
    TargetId := FThreadId;
    TargetHost := FEffectiveHost;
    TargetPort := FEffectivePort;
    ProfileSnap := FProfile;
  finally
    LeaveCriticalSection(FLock);
  end;

  if not IsMariaDbLoaded then
    Exit;

  // Buka koneksi bantu singkat untuk mengirim KILL QUERY <thread_id>
  AuxConn := mysql_init(nil);
  if AuxConn = nil then
    Exit;

  try
    ShortTimeout := 5;
    mysql_options(AuxConn, MYSQL_OPT_CONNECT_TIMEOUT, @ShortTimeout);
    mysql_options(AuxConn, MYSQL_OPT_READ_TIMEOUT, @ShortTimeout);
    mysql_options(AuxConn, MYSQL_OPT_WRITE_TIMEOUT, @ShortTimeout);

    ClientFlags := 0;
    if ProfileSnap.UseSSL then
      ClientFlags := ClientFlags or CLIENT_SSL;

    if mysql_real_connect(
         AuxConn,
         PAnsiChar(TargetHost),
         PAnsiChar(ProfileSnap.Username),
         PAnsiChar(ProfileSnap.TransientPassword),
         nil,
         LongWord(TargetPort),
         nil,
         ClientFlags
       ) <> nil then
    begin
      KillSql := Format('KILL QUERY %u', [TargetId]);
      mysql_real_query(AuxConn, PAnsiChar(KillSql), TMyULong(Length(KillSql)));
    end;
  finally
    mysql_close(AuxConn);
  end;
end;

procedure TMariaMysqlConnection.BeginTransaction;
var
  DummyMs: Double;
begin
  ExecuteNonQuery('START TRANSACTION;', DummyMs);
  FInTransaction := True;
end;

procedure TMariaMysqlConnection.CommitTransaction;
var
  DummyMs: Double;
begin
  ExecuteNonQuery('COMMIT;', DummyMs);
  FInTransaction := False;
end;

procedure TMariaMysqlConnection.RollbackTransaction;
var
  DummyMs: Double;
begin
  ExecuteNonQuery('ROLLBACK;', DummyMs);
  FInTransaction := False;
end;

function TMariaMysqlConnection.InTransaction: Boolean;
begin
  Result := IsConnected and FInTransaction;
end;

function TMariaMysqlConnection.PopServerMessages: TStringArray;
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

