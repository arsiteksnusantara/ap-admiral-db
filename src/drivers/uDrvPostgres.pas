unit uDrvPostgres;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Windows,
  uAppConstants, uAppConfig, uDbTypes, uDbInterfaces,
  uPagedBuffer, uSqlTokenizer, uSshTunnel, uLibPq;

type
  // =========================================================================
  // 1. STREAMING ROW READER POSTGRESQL (PQsetSingleRowMode, ZERO-BUFFER)
  // =========================================================================
  TPostgresRowStream = class(TInterfacedObject, IDbRowStream)
  private
    FConn: PPGconn;
    FCurrentRes: PPGresult;
    FFieldCount: Integer;
    FFieldNames: TStringArray;
    FFieldTypes: array of TDbFieldType;
    FPendingFirstRow: Boolean;
    FHasRow: Boolean;
    FEof: Boolean;

    procedure LoadMetadataFromRes(ARes: PPGresult);
    procedure DrainRemainingResults;
  public
    constructor Create(AConn: PPGconn; const ASql: string);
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
  // 2. DRIVER KONEKSI POSTGRESQL NATIVE (LIBPQ.DLL, WIN64, CANCELLABLE)
  // Mendukung SSH Tunnel, SSL/TLS, Single-Row Streaming, Notice & PQcancel
  // =========================================================================
  TPostgresConnection = class(TInterfacedObject, IDbConnection)
  private
    FConn: PPGconn;
    FProfile: TConnProfile;
    FTunnel: TSshTunnel;
    FConnected: Boolean;
    FLock: TRTLCriticalSection;
    FMessages: TStringArray;
    FQpcFreq: Int64;

    procedure EnsureConnected; inline;
    function NowTicks: Int64; inline;
    function TicksToMs(AStartTicks: Int64): Double; inline;
    procedure PushMessage(const AMsg: string);
    procedure RaisePgConnError(AConn: PPGconn; const AContext: string = '');
    class procedure RaisePgResultError(ARes: PPGresult; const AContext: string = '');
    class function EscapeConnInfoValue(const AValue: string): string;
    class function BuildConnInfo(const AProfile: TConnProfile;
      const AHost: string; APort: Word): string;
    class function MapPgOidToFieldType(AOid: TOid): TDbFieldType;
    class function MapPgOidToRawTypeName(AOid: TOid): string;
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

    // Pembatalan kueri thread-safe langsung dari Main Thread (PQcancel)
    procedure CancelCurrentQuery;

    // Kontrol transaksi manual
    procedure BeginTransaction;
    procedure CommitTransaction;
    procedure RollbackTransaction;
    function InTransaction: Boolean;

    function PopServerMessages: TStringArray;
  end;

implementation

procedure PgNoticeProcessor(AArg: Pointer; AMessage: PAnsiChar); cdecl;
var
  Msg: string;
begin
  if (AArg <> nil) and (AMessage <> nil) then
  begin
    Msg := Trim(string(AMessage));
    if Msg <> '' then
      TPostgresConnection(AArg).PushMessage(Msg);
  end;
end;

function DecodePgBytea(AData: PAnsiChar; ALen: LongInt): TBytes;
var
  UnescPtr: PByte;
  UnescLen: SizeUInt;
begin
  Result := nil;
  if (AData = nil) or (ALen <= 0) then
    Exit;

  if Assigned(PQunescapeBytea) and Assigned(PQfreemem) then
  begin
    UnescLen := 0;
    UnescPtr := PQunescapeBytea(PByte(AData), UnescLen);
    if UnescPtr <> nil then
    begin
      try
        if UnescLen > 0 then
        begin
          SetLength(Result, UnescLen);
          Move(UnescPtr^, Result[0], UnescLen);
        end;
      finally
        PQfreemem(UnescPtr);
      end;
      Exit;
    end;
  end;

  SetLength(Result, ALen);
  Move(AData^, Result[0], ALen);
end;

{ TPostgresRowStream }

constructor TPostgresRowStream.Create(AConn: PPGconn; const ASql: string);
var
  Status: LongInt;
begin
  inherited Create;
  FConn := AConn;
  FCurrentRes := nil;
  FFieldCount := 0;
  FPendingFirstRow := False;
  FHasRow := False;
  FEof := True;

  if (FConn = nil) or (not IsLibPqLoaded) then
    Exit;

  if PQsendQuery(FConn, PAnsiChar(ASql)) = 0 then
    raise EDbException.CreateDb(Trim(string(PQerrorMessage(FConn))));

  PQsetSingleRowMode(FConn);

  // Ambil hasil pertama untuk mengisi metadata kolom sebelum NextRow dipanggil
  FCurrentRes := PQgetResult(FConn);
  if FCurrentRes = nil then
    Exit;

  Status := PQresultStatus(FCurrentRes);
  case Status of
    PGRES_SINGLE_TUPLE:
      begin
        LoadMetadataFromRes(FCurrentRes);
        FPendingFirstRow := True;
        FEof := False;
      end;
    PGRES_TUPLES_OK:
      begin
        LoadMetadataFromRes(FCurrentRes);
        if PQntuples(FCurrentRes) > 0 then
        begin
          FPendingFirstRow := True;
          FEof := False;
        end
        else
        begin
          PQclear(FCurrentRes);
          FCurrentRes := nil;
          DrainRemainingResults;
          FEof := True;
        end;
      end;
    PGRES_COMMAND_OK, PGRES_EMPTY_QUERY:
      begin
        PQclear(FCurrentRes);
        FCurrentRes := nil;
        DrainRemainingResults;
        FEof := True;
      end;
  else
    try
      TPostgresConnection.RaisePgResultError(FCurrentRes);
    finally
      PQclear(FCurrentRes);
      FCurrentRes := nil;
      DrainRemainingResults;
    end;
  end;
end;

destructor TPostgresRowStream.Destroy;
begin
  Close;
  inherited Destroy;
end;

procedure TPostgresRowStream.LoadMetadataFromRes(ARes: PPGresult);
var
  I: Integer;
  PName: PAnsiChar;
begin
  FFieldCount := PQnfields(ARes);
  if FFieldCount <= 0 then
    Exit;

  SetLength(FFieldNames, FFieldCount);
  SetLength(FFieldTypes, FFieldCount);
  for I := 0 to FFieldCount - 1 do
  begin
    PName := PQfname(ARes, I);
    if PName <> nil then
      FFieldNames[I] := string(PName)
    else
      FFieldNames[I] := Format('col_%d', [I + 1]);
    FFieldTypes[I] := TPostgresConnection.MapPgOidToFieldType(PQftype(ARes, I));
  end;
end;

procedure TPostgresRowStream.DrainRemainingResults;
var
  Res: PPGresult;
begin
  if (FConn = nil) or (not IsLibPqLoaded) then
    Exit;

  repeat
    Res := PQgetResult(FConn);
    if Res <> nil then
      PQclear(Res);
  until Res = nil;
end;

function TPostgresRowStream.GetFieldCount: Integer;
begin
  Result := FFieldCount;
end;

function TPostgresRowStream.GetFieldName(AIndex: Integer): string;
begin
  if (AIndex >= 0) and (AIndex < FFieldCount) then
    Result := FFieldNames[AIndex]
  else
    Result := '';
end;

function TPostgresRowStream.GetFieldType(AIndex: Integer): TDbFieldType;
begin
  if (AIndex >= 0) and (AIndex < FFieldCount) then
    Result := FFieldTypes[AIndex]
  else
    Result := ftUnknown;
end;

function TPostgresRowStream.NextRow: Boolean;
var
  Status: LongInt;
begin
  Result := False;
  if FEof then
    Exit;

  if FPendingFirstRow then
  begin
    FPendingFirstRow := False;
    FHasRow := (FCurrentRes <> nil) and (PQntuples(FCurrentRes) > 0);
    Exit(FHasRow);
  end;

  if FCurrentRes <> nil then
  begin
    PQclear(FCurrentRes);
    FCurrentRes := nil;
  end;

  FHasRow := False;
  if (FConn = nil) or (not IsLibPqLoaded) then
  begin
    FEof := True;
    Exit;
  end;

  FCurrentRes := PQgetResult(FConn);
  if FCurrentRes = nil then
  begin
    FEof := True;
    Exit;
  end;

  Status := PQresultStatus(FCurrentRes);
  if Status = PGRES_SINGLE_TUPLE then
  begin
    FHasRow := True;
    Exit(True);
  end;

  if (Status = PGRES_TUPLES_OK) or (Status = PGRES_COMMAND_OK) or (Status = PGRES_EMPTY_QUERY) then
  begin
    PQclear(FCurrentRes);
    FCurrentRes := nil;
    DrainRemainingResults;
    FEof := True;
    Exit(False);
  end;

  try
    TPostgresConnection.RaisePgResultError(FCurrentRes);
  finally
    PQclear(FCurrentRes);
    FCurrentRes := nil;
    DrainRemainingResults;
    FEof := True;
  end;
end;

function TPostgresRowStream.IsNull(ACol: Integer): Boolean;
begin
  if (not FHasRow) or (FCurrentRes = nil) or (ACol < 0) or (ACol >= FFieldCount) then
    Exit(True);
  Result := (PQgetisnull(FCurrentRes, 0, ACol) <> 0);
end;

function TPostgresRowStream.GetString(ACol: Integer): string;
var
  PVal: PAnsiChar;
  Len: LongInt;
begin
  Result := '';
  if (not FHasRow) or (FCurrentRes = nil) or (ACol < 0) or (ACol >= FFieldCount) then
    Exit;

  if PQgetisnull(FCurrentRes, 0, ACol) <> 0 then
    Exit;

  PVal := PQgetvalue(FCurrentRes, 0, ACol);
  Len := PQgetlength(FCurrentRes, 0, ACol);

  if FFieldTypes[ACol] = ftBlob then
    Result := Format('<BLOB: %d B>', [Length(DecodePgBytea(PVal, Len))])
  else if (PVal <> nil) and (Len > 0) then
    SetString(Result, PVal, Len);
end;

function TPostgresRowStream.GetBytes(ACol: Integer): TBytes;
var
  PVal: PAnsiChar;
  Len: LongInt;
begin
  Result := nil;
  if (not FHasRow) or (FCurrentRes = nil) or (ACol < 0) or (ACol >= FFieldCount) then
    Exit;

  if PQgetisnull(FCurrentRes, 0, ACol) <> 0 then
    Exit;

  PVal := PQgetvalue(FCurrentRes, 0, ACol);
  Len := PQgetlength(FCurrentRes, 0, ACol);

  if FFieldTypes[ACol] = ftBlob then
    Result := DecodePgBytea(PVal, Len)
  else if (PVal <> nil) and (Len > 0) then
  begin
    SetLength(Result, Len);
    Move(PVal^, Result[0], Len);
  end;
end;

procedure TPostgresRowStream.Close;
begin
  FHasRow := False;
  FPendingFirstRow := False;
  if (FCurrentRes <> nil) and IsLibPqLoaded then
    PQclear(FCurrentRes);
  FCurrentRes := nil;

  if not FEof then
    DrainRemainingResults;
  FEof := True;
end;

{ TPostgresConnection }

constructor TPostgresConnection.Create;
begin
  inherited Create;
  InitCriticalSection(FLock);
  FConn := nil;
  FTunnel := nil;
  FConnected := False;
  FMessages := nil;
  if not QueryPerformanceFrequency(FQpcFreq) then
    FQpcFreq := 1000;
end;

destructor TPostgresConnection.Destroy;
begin
  Disconnect;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

procedure TPostgresConnection.EnsureConnected; inline;
begin
  if (not FConnected) or (FConn = nil) then
    raise EDbException.CreateDb('Koneksi PostgreSQL belum terhubung.');
end;

function TPostgresConnection.NowTicks: Int64; inline;
begin
  QueryPerformanceCounter(Result);
end;

function TPostgresConnection.TicksToMs(AStartTicks: Int64): Double; inline;
var
  EndTicks: Int64;
begin
  QueryPerformanceCounter(EndTicks);
  if FQpcFreq > 0 then
    Result := ((EndTicks - AStartTicks) * 1000.0) / FQpcFreq
  else
    Result := 0.0;
end;

procedure TPostgresConnection.PushMessage(const AMsg: string);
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

procedure TPostgresConnection.RaisePgConnError(AConn: PPGconn;
  const AContext: string);
var
  Msg: string;
begin
  if (AConn <> nil) and IsLibPqLoaded then
    Msg := Trim(string(PQerrorMessage(AConn)))
  else
    Msg := 'Kesalahan koneksi PostgreSQL tidak diketahui.';

  if AContext <> '' then
    Msg := AContext + ': ' + Msg;

  raise EDbException.CreateDb(Msg);
end;

class procedure TPostgresConnection.RaisePgResultError(ARes: PPGresult;
  const AContext: string);
var
  Msg, SqlState: string;
  PState, PMsg: PAnsiChar;
begin
  SqlState := '';
  Msg := 'Kesalahan eksekusi PostgreSQL tidak diketahui.';

  if (ARes <> nil) and IsLibPqLoaded then
  begin
    PState := PQresultErrorField(ARes, PG_DIAG_SQLSTATE);
    if PState <> nil then
      SqlState := string(PState);

    PMsg := PQresultErrorMessage(ARes);
    if PMsg <> nil then
      Msg := Trim(string(PMsg));
  end;

  if AContext <> '' then
    Msg := AContext + ': ' + Msg;

  raise EDbException.CreateDb(Msg, 0, SqlState);
end;

class function TPostgresConnection.EscapeConnInfoValue(
  const AValue: string): string;
var
  I, Len, OutPos: SizeInt;
  Buf: string;
  Ch: AnsiChar;
begin
  Len := Length(AValue);
  if Len = 0 then
    Exit('''''');

  SetLength(Buf, (Len * 2) + 2);
  Buf[1] := '''';
  OutPos := 2;

  for I := 1 to Len do
  begin
    Ch := AValue[I];
    if (Ch = '''') or (Ch = '\') then
    begin
      Buf[OutPos] := '\';
      Inc(OutPos);
    end;
    Buf[OutPos] := Ch;
    Inc(OutPos);
  end;

  Buf[OutPos] := '''';
  SetLength(Buf, OutPos);
  Result := Buf;
end;

class function TPostgresConnection.BuildConnInfo(const AProfile: TConnProfile;
  const AHost: string; APort: Word): string;
var
  SslModeStr: string;
  TimeoutVal: Integer;
begin
  TimeoutVal := AProfile.TimeoutSec;
  if TimeoutVal <= 0 then
    TimeoutVal := DEFAULT_QUERY_TIMEOUT_SEC;

  Result :=
    'host=' + EscapeConnInfoValue(AHost) +
    ' port=' + IntToStr(APort) +
    ' connect_timeout=' + IntToStr(TimeoutVal) +
    ' application_name=' + EscapeConnInfoValue(APP_NAME) +
    ' client_encoding=''UTF8''';

  if Trim(AProfile.Database) <> '' then
    Result := Result + ' dbname=' + EscapeConnInfoValue(Trim(AProfile.Database));

  if Trim(AProfile.Username) <> '' then
    Result := Result + ' user=' + EscapeConnInfoValue(AProfile.Username);

  if AProfile.TransientPassword <> '' then
    Result := Result + ' password=' + EscapeConnInfoValue(AProfile.TransientPassword);

  SslModeStr := Trim(AProfile.SSLMode);
  if SslModeStr = '' then
  begin
    if AProfile.UseSSL then
      SslModeStr := 'require'
    else
      SslModeStr := 'prefer';
  end;
  Result := Result + ' sslmode=' + EscapeConnInfoValue(SslModeStr);
end;

class function TPostgresConnection.MapPgOidToFieldType(
  AOid: TOid): TDbFieldType;
begin
  case AOid of
    PG_OID_BOOL:
      Result := ftBoolean;
    PG_OID_INT2, PG_OID_INT4, PG_OID_OID:
      Result := ftInteger;
    PG_OID_INT8:
      Result := ftBigInt;
    PG_OID_FLOAT4, PG_OID_FLOAT8:
      Result := ftFloat;
    PG_OID_NUMERIC, PG_OID_MONEY:
      Result := ftDecimal;
    PG_OID_DATE:
      Result := ftDate;
    PG_OID_TIME, PG_OID_TIMETZ:
      Result := ftTime;
    PG_OID_TIMESTAMP, PG_OID_TIMESTAMPTZ:
      Result := ftDateTime;
    PG_OID_BYTEA:
      Result := ftBlob;
    PG_OID_JSON, PG_OID_JSONB:
      Result := ftJson;
    PG_OID_UUID:
      Result := ftUuid;
    PG_OID_TEXT, PG_OID_XML:
      Result := ftText;
  else
    Result := ftString;
  end;
end;

class function TPostgresConnection.MapPgOidToRawTypeName(AOid: TOid): string;
begin
  case AOid of
    PG_OID_BOOL:        Result := 'boolean';
    PG_OID_BYTEA:       Result := 'bytea';
    PG_OID_CHAR:        Result := 'char';
    PG_OID_NAME:        Result := 'name';
    PG_OID_INT8:        Result := 'bigint';
    PG_OID_INT2:        Result := 'smallint';
    PG_OID_INT4:        Result := 'integer';
    PG_OID_TEXT:        Result := 'text';
    PG_OID_OID:         Result := 'oid';
    PG_OID_JSON:        Result := 'json';
    PG_OID_XML:         Result := 'xml';
    PG_OID_FLOAT4:      Result := 'real';
    PG_OID_FLOAT8:      Result := 'double precision';
    PG_OID_MONEY:       Result := 'money';
    PG_OID_BPCHAR:      Result := 'character';
    PG_OID_VARCHAR:     Result := 'varchar';
    PG_OID_DATE:        Result := 'date';
    PG_OID_TIME:        Result := 'time';
    PG_OID_TIMESTAMP:   Result := 'timestamp';
    PG_OID_TIMESTAMPTZ: Result := 'timestamptz';
    PG_OID_INTERVAL:    Result := 'interval';
    PG_OID_TIMETZ:      Result := 'timetz';
    PG_OID_BIT:         Result := 'bit';
    PG_OID_VARBIT:      Result := 'varbit';
    PG_OID_NUMERIC:     Result := 'numeric';
    PG_OID_UUID:        Result := 'uuid';
    PG_OID_JSONB:       Result := 'jsonb';
  else
    Result := Format('oid(%u)', [AOid]);
  end;
end;

procedure TPostgresConnection.Connect(const AProfile: TConnProfile);
var
  TargetHost, ConnInfo: string;
  TargetPort: Word;
  Handle: PPGconn;
begin
  Disconnect;

  if not LoadLibPqLibrary then
    raise EDbException.CreateDb('Gagal memuat libpq.dll: ' + GetLibPqLastLoadError);

  TargetHost := Trim(AProfile.Host);
  if TargetHost = '' then
    TargetHost := '127.0.0.1';

  TargetPort := AProfile.Port;
  if TargetPort = 0 then
    TargetPort := DEFAULT_PORT_POSTGRES;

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

  ConnInfo := BuildConnInfo(AProfile, TargetHost, TargetPort);
  Handle := PQconnectdb(PAnsiChar(ConnInfo));
  if (Handle = nil) or (PQstatus(Handle) <> CONNECTION_OK) then
  begin
    try
      RaisePgConnError(Handle, 'Gagal terhubung ke PostgreSQL');
    finally
      if Handle <> nil then
        PQfinish(Handle);
      if FTunnel <> nil then
      begin
        FTunnel.Stop;
        FreeAndNil(FTunnel);
      end;
    end;
  end;

  PQsetClientEncoding(Handle, 'UTF8');
  PQsetNoticeProcessor(Handle, @PgNoticeProcessor, Self);

  EnterCriticalSection(FLock);
  try
    FConn := Handle;
    FProfile := AProfile;
    FConnected := True;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TPostgresConnection.Disconnect;
begin
  EnterCriticalSection(FLock);
  try
    if (FConn <> nil) and IsLibPqLoaded then
      PQfinish(FConn);
    FConn := nil;
    FConnected := False;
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

function TPostgresConnection.IsConnected: Boolean;
begin
  Result := FConnected and (FConn <> nil) and IsLibPqLoaded and (PQstatus(FConn) = CONNECTION_OK);
end;

function TPostgresConnection.Ping: Boolean;
var
  Res: PPGresult;
begin
  Result := False;
  if not IsConnected then
    Exit;

  Res := PQexec(FConn, 'SELECT 1;');
  if Res <> nil then
  begin
    try
      Result := (PQresultStatus(Res) = PGRES_TUPLES_OK);
    finally
      PQclear(Res);
    end;
  end;
end;

function TPostgresConnection.GetEngineType: TDbEngineType;
begin
  Result := dePostgreSQL;
end;

function TPostgresConnection.GetServerVersion: string;
var
  PVer: PAnsiChar;
  VerNum: LongInt;
begin
  if IsConnected then
  begin
    PVer := PQparameterStatus(FConn, 'server_version');
    if PVer <> nil then
      Exit('PostgreSQL ' + string(PVer));

    VerNum := PQserverVersion(FConn);
    if VerNum > 0 then
      Exit(Format('PostgreSQL %d.%d', [VerNum div 10000, VerNum mod 100]));
  end;
  Result := 'PostgreSQL';
end;

function TPostgresConnection.GetCurrentDatabase: string;
var
  PDb: PAnsiChar;
begin
  if IsConnected then
  begin
    PDb := PQdb(FConn);
    if PDb <> nil then
      Exit(string(PDb));
  end;
  Result := Trim(FProfile.Database);
end;

function TPostgresConnection.GetProfile: TConnProfile;
begin
  Result := FProfile;
end;

function TPostgresConnection.ExecuteQuery(const ASql: string;
  out AAffectedRows: Int64; out AElapsedMs: Double): IDbResultSet;
var
  StartTicks: Int64;
  Res: PPGresult;
  Status, FieldCount, C, TupleCount, R: LongInt;
  RS: TPagedResultSet;
  FieldTypes: array of TDbFieldType;
  ColName: string;
  PName, PVal, PCmdTuples: PAnsiChar;
  Oid: TOid;
  RowIdx: Int64;
  Truncated, CancelSent: Boolean;
  RawBytes: TBytes;

  procedure InitResultSetMeta(ARes: PPGresult);
  var
    K: LongInt;
  begin
    if RS <> nil then
      Exit;

    FieldCount := PQnfields(ARes);
    RS := TPagedResultSet.Create(
      AppConfig.Query.MaxBufferRows,
      AppConfig.Query.DefaultPageSize
    );
    Result := RS;
    RS.ReserveColumns(FieldCount);
    SetLength(FieldTypes, FieldCount);

    for K := 0 to FieldCount - 1 do
    begin
      PName := PQfname(ARes, K);
      if PName <> nil then
        ColName := string(PName)
      else
        ColName := Format('col_%d', [K + 1]);
      Oid := PQftype(ARes, K);
      FieldTypes[K] := MapPgOidToFieldType(Oid);
      RS.SetColumn(K, ColName, MapPgOidToRawTypeName(Oid), FieldTypes[K]);
    end;
  end;

  procedure AppendTuple(ARes: PPGresult; ATupIdx: LongInt);
  var
    K, ValLen: LongInt;
  begin
    RowIdx := RS.AppendRow;
    if RowIdx < 0 then
    begin
      Truncated := True;
      Exit;
    end;

    for K := 0 to FieldCount - 1 do
    begin
      if PQgetisnull(ARes, ATupIdx, K) <> 0 then
        RS.SetCellNull(RowIdx, K)
      else
      begin
        PVal := PQgetvalue(ARes, ATupIdx, K);
        ValLen := PQgetlength(ARes, ATupIdx, K);
        if FieldTypes[K] = ftBlob then
        begin
          RawBytes := DecodePgBytea(PVal, ValLen);
          if Length(RawBytes) > 0 then
            RS.SetCellBytes(RowIdx, K, @RawBytes[0], Length(RawBytes))
          else
            RS.SetCellBytes(RowIdx, K, Pointer(1), 0);
        end
        else
          RS.SetCellPChar(RowIdx, K, PVal, ValLen);
      end;
    end;
  end;

begin
  EnsureConnected;
  Result := nil;
  AAffectedRows := 0;
  AElapsedMs := 0.0;

  if Trim(ASql) = '' then
    Exit;

  StartTicks := NowTicks;
  if PQsendQuery(FConn, PAnsiChar(ASql)) = 0 then
    RaisePgConnError(FConn);

  PQsetSingleRowMode(FConn);

  RS := nil;
  FieldCount := 0;
  Truncated := False;
  CancelSent := False;

  while True do
  begin
    Res := PQgetResult(FConn);
    if Res = nil then
      Break;

    try
      Status := PQresultStatus(Res);
      case Status of
        PGRES_SINGLE_TUPLE:
          begin
            if not Truncated then
            begin
              InitResultSetMeta(Res);
              AppendTuple(Res, 0);
              if Truncated and (not CancelSent) then
              begin
                CancelCurrentQuery;
                CancelSent := True;
              end;
            end;
          end;
        PGRES_TUPLES_OK:
          begin
            if not Truncated then
            begin
              InitResultSetMeta(Res);
              TupleCount := PQntuples(Res);
              for R := 0 to TupleCount - 1 do
              begin
                AppendTuple(Res, R);
                if Truncated then
                  Break;
              end;
            end;
          end;
        PGRES_COMMAND_OK:
          begin
            PCmdTuples := PQcmdTuples(Res);
            if PCmdTuples <> nil then
              AAffectedRows := StrToInt64Def(Trim(string(PCmdTuples)), 0);
          end;
        PGRES_EMPTY_QUERY:
          ;
      else
        // Abaikan pesan error pembatalan jika memang sengaja dihentikan akibat MaxBufferRows
        if not Truncated then
        begin
          try
            RaisePgResultError(Res);
          finally
            PQclear(Res);
            Res := nil;
            repeat
              Res := PQgetResult(FConn);
              if Res <> nil then
                PQclear(Res);
            until Res = nil;
          end;
        end;
      end;
    finally
      if Res <> nil then
        PQclear(Res);
    end;
  end;

  if RS <> nil then
    AAffectedRows := RS.getRowCount;

  AElapsedMs := TicksToMs(StartTicks);
end;

function TPostgresConnection.ExecuteNonQuery(const ASql: string;
  out AElapsedMs: Double): Int64;
var
  StartTicks: Int64;
  Res: PPGresult;
  Status: LongInt;
  PCmdTuples: PAnsiChar;
begin
  EnsureConnected;
  Result := 0;
  AElapsedMs := 0.0;

  if Trim(ASql) = '' then
    Exit;

  StartTicks := NowTicks;
  Res := PQexec(FConn, PAnsiChar(ASql));
  if Res = nil then
    RaisePgConnError(FConn);

  try
    Status := PQresultStatus(Res);
    case Status of
      PGRES_COMMAND_OK:
        begin
          PCmdTuples := PQcmdTuples(Res);
          if PCmdTuples <> nil then
            Result := StrToInt64Def(Trim(string(PCmdTuples)), 0);
        end;
      PGRES_TUPLES_OK:
        Result := PQntuples(Res);
      PGRES_EMPTY_QUERY:
        Result := 0;
    else
      RaisePgResultError(Res);
    end;
  finally
    PQclear(Res);
  end;

  AElapsedMs := TicksToMs(StartTicks);
end;

function TPostgresConnection.ExecuteScript(const ASql: string;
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

  Stmts := TSqlTokenizer.SplitStatements(ASql, dePostgreSQL);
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

function TPostgresConnection.OpenRowStream(const ASql: string): IDbRowStream;
begin
  EnsureConnected;
  Result := TPostgresRowStream.Create(FConn, ASql);
end;

procedure TPostgresConnection.CancelCurrentQuery;
var
  CancelObj: PPGcancel;
  ErrBuf: array[0..255] of AnsiChar;
begin
  if not IsLibPqLoaded then
    Exit;

  CancelObj := nil;
  EnterCriticalSection(FLock);
  try
    if FConnected and (FConn <> nil) then
      CancelObj := PQgetCancel(FConn);
  finally
    LeaveCriticalSection(FLock);
  end;

  if CancelObj <> nil then
  begin
    try
      ErrBuf[0] := #0;
      PQcancel(CancelObj, @ErrBuf[0], SizeOf(ErrBuf));
    finally
      PQfreeCancel(CancelObj);
    end;
  end;
end;

procedure TPostgresConnection.BeginTransaction;
var
  DummyMs: Double;
begin
  ExecuteNonQuery('BEGIN;', DummyMs);
end;

procedure TPostgresConnection.CommitTransaction;
var
  DummyMs: Double;
begin
  ExecuteNonQuery('COMMIT;', DummyMs);
end;

procedure TPostgresConnection.RollbackTransaction;
var
  DummyMs: Double;
begin
  ExecuteNonQuery('ROLLBACK;', DummyMs);
end;

function TPostgresConnection.InTransaction: Boolean;
var
  TxStat: LongInt;
begin
  if not IsConnected then
    Exit(False);
  TxStat := PQtransactionStatus(FConn);
  Result := (TxStat = PQTRANS_INTRANS) or (TxStat = PQTRANS_INERROR);
end;

function TPostgresConnection.PopServerMessages: TStringArray;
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

