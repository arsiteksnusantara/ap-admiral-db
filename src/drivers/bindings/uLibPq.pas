unit uLibPq;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, DynLibs, Windows, uAppConstants;

const
  // =========================================================================
  // 1. STATUS KONEKSI (ConnStatusType)
  // =========================================================================
  CONNECTION_OK                  = 0;
  CONNECTION_BAD                 = 1;
  CONNECTION_STARTED             = 2;
  CONNECTION_MADE                = 3;
  CONNECTION_AWAITING_RESPONSE   = 4;
  CONNECTION_AUTH_OK             = 5;
  CONNECTION_SETENV              = 6;
  CONNECTION_SSL_STARTUP         = 7;
  CONNECTION_NEEDED              = 8;

  // =========================================================================
  // 2. STATUS TRANSAKSI (PGTransactionStatusType)
  // =========================================================================
  PQTRANS_IDLE    = 0; // Tidak dalam transaksi
  PQTRANS_ACTIVE  = 1; // Perintah sedang berjalan
  PQTRANS_INTRANS = 2; // Idle di dalam blok transaksi valid
  PQTRANS_INERROR = 3; // Idle di dalam blok transaksi yang gagal (butuh ROLLBACK)
  PQTRANS_UNKNOWN = 4; // Koneksi terputus / tidak diketahui

  // =========================================================================
  // 3. STATUS HASIL EKSEKUSI (ExecStatusType)
  // =========================================================================
  PGRES_EMPTY_QUERY     = 0;
  PGRES_COMMAND_OK      = 1;
  PGRES_TUPLES_OK       = 2;
  PGRES_COPY_OUT        = 3;
  PGRES_COPY_IN         = 4;
  PGRES_BAD_RESPONSE    = 5;
  PGRES_NONFATAL_ERROR  = 6;
  PGRES_FATAL_ERROR     = 7;
  PGRES_COPY_BOTH       = 8;
  PGRES_SINGLE_TUPLE    = 9;
  PGRES_PIPELINE_SYNC   = 10;
  PGRES_PIPELINE_ABORTED = 11;

  // =========================================================================
  // 4. KODE FIELD DIAGNOSTIK ERROR (PQresultErrorField)
  // =========================================================================
  PG_DIAG_SEVERITY        = Ord('S');
  PG_DIAG_SQLSTATE        = Ord('C');
  PG_DIAG_MESSAGE_PRIMARY = Ord('M');
  PG_DIAG_MESSAGE_DETAIL  = Ord('D');
  PG_DIAG_MESSAGE_HINT    = Ord('H');
  PG_DIAG_STATEMENT_POS   = Ord('P');

  // =========================================================================
  // 5. OID TIPE DATA POSTGRESQL UMUM (pg_type.h)
  // =========================================================================
  PG_OID_BOOL        = 16;
  PG_OID_BYTEA       = 17;
  PG_OID_CHAR        = 18;
  PG_OID_NAME        = 19;
  PG_OID_INT8        = 20;
  PG_OID_INT2        = 21;
  PG_OID_INT4        = 23;
  PG_OID_TEXT        = 25;
  PG_OID_OID         = 26;
  PG_OID_JSON        = 114;
  PG_OID_XML         = 142;
  PG_OID_FLOAT4      = 700;
  PG_OID_FLOAT8      = 701;
  PG_OID_MONEY       = 790;
  PG_OID_BPCHAR      = 1042;
  PG_OID_VARCHAR     = 1043;
  PG_OID_DATE        = 1082;
  PG_OID_TIME        = 1083;
  PG_OID_TIMESTAMP   = 1114;
  PG_OID_TIMESTAMPTZ = 1184;
  PG_OID_INTERVAL    = 1186;
  PG_OID_TIMETZ      = 1266;
  PG_OID_BIT         = 1560;
  PG_OID_VARBIT      = 1562;
  PG_OID_NUMERIC     = 1700;
  PG_OID_UUID        = 2950;
  PG_OID_JSONB       = 3802;

type
  PPGconn   = Pointer;
  PPGresult = Pointer;
  PPGcancel = Pointer;
  TOid      = LongWord;

  // Callback penerima RAISE NOTICE / WARNING dari server PostgreSQL
  TPQnoticeProcessor = procedure(AArg: Pointer; AMessage: PAnsiChar); cdecl;

  // =========================================================================
  // 6. DEKLARASI POINTER FUNGSI C-API LIBPQ.DLL (WIN64 CDECL)
  // =========================================================================
  TPQlibVersion           = function: LongInt; cdecl;
  TPQconnectdb            = function(AConnInfo: PAnsiChar): PPGconn; cdecl;
  TPQconnectdbParams      = function(AKeywords, AValues: PPAnsiChar;
                              AExpandDbName: LongInt): PPGconn; cdecl;
  TPQfinish               = procedure(AConn: PPGconn); cdecl;
  TPQreset                = procedure(AConn: PPGconn); cdecl;
  TPQstatus               = function(AConn: PPGconn): LongInt; cdecl;
  TPQtransactionStatus    = function(AConn: PPGconn): LongInt; cdecl;
  TPQparameterStatus      = function(AConn: PPGconn; AParamName: PAnsiChar): PAnsiChar; cdecl;
  TPQserverVersion        = function(AConn: PPGconn): LongInt; cdecl;
  TPQdb                   = function(AConn: PPGconn): PAnsiChar; cdecl;
  TPQerrorMessage         = function(AConn: PPGconn): PAnsiChar; cdecl;
  TPQsetClientEncoding    = function(AConn: PPGconn; AEncoding: PAnsiChar): LongInt; cdecl;
  TPQsetNoticeProcessor   = function(AConn: PPGconn; AProc: TPQnoticeProcessor;
                              AArg: Pointer): TPQnoticeProcessor; cdecl;

  // Eksekusi sinkron & streaming single-row
  TPQexec                 = function(AConn: PPGconn; AQuery: PAnsiChar): PPGresult; cdecl;
  TPQsendQuery            = function(AConn: PPGconn; AQuery: PAnsiChar): LongInt; cdecl;
  TPQsetSingleRowMode     = function(AConn: PPGconn): LongInt; cdecl;
  TPQgetResult            = function(AConn: PPGconn): PPGresult; cdecl;
  TPQclear                = procedure(ARes: PPGresult); cdecl;
  TPQresultStatus         = function(ARes: PPGresult): LongInt; cdecl;
  TPQresStatus            = function(AStatus: LongInt): PAnsiChar; cdecl;
  TPQresultErrorMessage   = function(ARes: PPGresult): PAnsiChar; cdecl;
  TPQresultErrorField     = function(ARes: PPGresult; AFieldCode: LongInt): PAnsiChar; cdecl;

  // Inspeksi metadata & pembacaan sel
  TPQntuples              = function(ARes: PPGresult): LongInt; cdecl;
  TPQnfields              = function(ARes: PPGresult): LongInt; cdecl;
  TPQfname                = function(ARes: PPGresult; AFieldNum: LongInt): PAnsiChar; cdecl;
  TPQftype                = function(ARes: PPGresult; AFieldNum: LongInt): TOid; cdecl;
  TPQfmod                 = function(ARes: PPGresult; AFieldNum: LongInt): LongInt; cdecl;
  TPQfsize                = function(ARes: PPGresult; AFieldNum: LongInt): LongInt; cdecl;
  TPQfformat              = function(ARes: PPGresult; AFieldNum: LongInt): LongInt; cdecl;
  TPQgetvalue             = function(ARes: PPGresult; ATupNum, AFieldNum: LongInt): PAnsiChar; cdecl;
  TPQgetlength            = function(ARes: PPGresult; ATupNum, AFieldNum: LongInt): LongInt; cdecl;
  TPQgetisnull            = function(ARes: PPGresult; ATupNum, AFieldNum: LongInt): LongInt; cdecl;
  TPQcmdTuples            = function(ARes: PPGresult): PAnsiChar; cdecl;

  // Pembatalan kueri thread-safe (tombol Stop)
  TPQgetCancel            = function(AConn: PPGconn): PPGcancel; cdecl;
  TPQfreeCancel           = procedure(ACancel: PPGcancel); cdecl;
  TPQcancel               = function(ACancel: PPGcancel; AErrBuf: PAnsiChar;
                              AErrBufSize: LongInt): LongInt; cdecl;

  // Escaping, decoding bytea & manajemen memori libpq
  TPQescapeStringConn     = function(AConn: PPGconn; ATo, AFrom: PAnsiChar;
                              ALength: SizeUInt; AError: PLongInt): SizeUInt; cdecl;
  TPQescapeLiteral        = function(AConn: PPGconn; AStr: PAnsiChar;
                              ALen: SizeUInt): PAnsiChar; cdecl;
  TPQescapeIdentifier     = function(AConn: PPGconn; AStr: PAnsiChar;
                              ALen: SizeUInt): PAnsiChar; cdecl;
  TPQunescapeBytea        = function(AStrText: PByte; out ARetLen: SizeUInt): PByte; cdecl;
  TPQfreemem              = procedure(APtr: Pointer); cdecl;

var
  PQlibVersion:         TPQlibVersion = nil;
  PQconnectdb:          TPQconnectdb = nil;
  PQconnectdbParams:    TPQconnectdbParams = nil;
  PQfinish:             TPQfinish = nil;
  PQreset:              TPQreset = nil;
  PQstatus:             TPQstatus = nil;
  PQtransactionStatus:  TPQtransactionStatus = nil;
  PQparameterStatus:    TPQparameterStatus = nil;
  PQserverVersion:      TPQserverVersion = nil;
  PQdb:                 TPQdb = nil;
  PQerrorMessage:       TPQerrorMessage = nil;
  PQsetClientEncoding:  TPQsetClientEncoding = nil;
  PQsetNoticeProcessor: TPQsetNoticeProcessor = nil;

  PQexec:               TPQexec = nil;
  PQsendQuery:          TPQsendQuery = nil;
  PQsetSingleRowMode:   TPQsetSingleRowMode = nil;
  PQgetResult:          TPQgetResult = nil;
  PQclear:              TPQclear = nil;
  PQresultStatus:       TPQresultStatus = nil;
  PQresStatus:          TPQresStatus = nil;
  PQresultErrorMessage: TPQresultErrorMessage = nil;
  PQresultErrorField:   TPQresultErrorField = nil;

  PQntuples:            TPQntuples = nil;
  PQnfields:            TPQnfields = nil;
  PQfname:              TPQfname = nil;
  PQftype:              TPQftype = nil;
  PQfmod:               TPQfmod = nil;
  PQfsize:              TPQfsize = nil;
  PQfformat:            TPQfformat = nil;
  PQgetvalue:           TPQgetvalue = nil;
  PQgetlength:          TPQgetlength = nil;
  PQgetisnull:          TPQgetisnull = nil;
  PQcmdTuples:          TPQcmdTuples = nil;

  PQgetCancel:          TPQgetCancel = nil;
  PQfreeCancel:         TPQfreeCancel = nil;
  PQcancel:             TPQcancel = nil;

  PQescapeStringConn:   TPQescapeStringConn = nil;
  PQescapeLiteral:      TPQescapeLiteral = nil;
  PQescapeIdentifier:   TPQescapeIdentifier = nil;
  PQunescapeBytea:      TPQunescapeBytea = nil;
  PQfreemem:            TPQfreemem = nil;

// Pemuatan dinamis libpq.dll (Win64)
function LoadLibPqLibrary(const ADllPath: string = ''): Boolean;
procedure UnloadLibPqLibrary;
function IsLibPqLoaded: Boolean; inline;
function GetLibPqLastLoadError: string;

implementation

var
  GPqHandle: TLibHandle = NilHandle;
  GPqLoadError: string = '';

procedure ResetProcPointers; inline;
begin
  PQlibVersion         := nil;
  PQconnectdb          := nil;
  PQconnectdbParams    := nil;
  PQfinish             := nil;
  PQreset              := nil;
  PQstatus             := nil;
  PQtransactionStatus  := nil;
  PQparameterStatus    := nil;
  PQserverVersion      := nil;
  PQdb                 := nil;
  PQerrorMessage       := nil;
  PQsetClientEncoding  := nil;
  PQsetNoticeProcessor := nil;

  PQexec               := nil;
  PQsendQuery          := nil;
  PQsetSingleRowMode   := nil;
  PQgetResult          := nil;
  PQclear              := nil;
  PQresultStatus       := nil;
  PQresStatus          := nil;
  PQresultErrorMessage := nil;
  PQresultErrorField   := nil;

  PQntuples            := nil;
  PQnfields            := nil;
  PQfname              := nil;
  PQftype              := nil;
  PQfmod               := nil;
  PQfsize              := nil;
  PQfformat            := nil;
  PQgetvalue           := nil;
  PQgetlength          := nil;
  PQgetisnull          := nil;
  PQcmdTuples          := nil;

  PQgetCancel          := nil;
  PQfreeCancel         := nil;
  PQcancel             := nil;

  PQescapeStringConn   := nil;
  PQescapeLiteral      := nil;
  PQescapeIdentifier   := nil;
  PQunescapeBytea      := nil;
  PQfreemem            := nil;
end;

function LoadLibPqLibrary(const ADllPath: string): Boolean;
var
  TargetPath: string;

  function BindProc(const AName: PAnsiChar; ARequired: Boolean = True): Pointer;
  begin
    Result := GetProcedureAddress(GPqHandle, AName);
    if (Result = nil) and ARequired and (GPqLoadError = '') then
      GPqLoadError := Format('Simbol %s tidak ditemukan pada %s.', [string(AName), TargetPath]);
  end;

begin
  if GPqHandle <> NilHandle then
    Exit(True);

  Result := False;
  GPqLoadError := '';

  if ADllPath <> '' then
    TargetPath := ADllPath
  else
    TargetPath := GetAppBaseDir + DLL_LIBPQ;

  if not FileExists(TargetPath) then
  begin
    GPqLoadError := 'File tidak ditemukan: ' + TargetPath;
    Exit;
  end;

  GPqHandle := DynLibs.LoadLibrary(TargetPath);
  if GPqHandle = NilHandle then
  begin
    GPqLoadError := Format('Gagal memuat %s (WinError %d). Pastikan libcrypto/libssl x64 tersedia.', [TargetPath, GetLastError]);
    Exit;
  end;

  Pointer(PQlibVersion)         := BindProc('PQlibVersion', False);
  Pointer(PQconnectdb)          := BindProc('PQconnectdb');
  Pointer(PQconnectdbParams)    := BindProc('PQconnectdbParams', False);
  Pointer(PQfinish)             := BindProc('PQfinish');
  Pointer(PQreset)              := BindProc('PQreset');
  Pointer(PQstatus)             := BindProc('PQstatus');
  Pointer(PQtransactionStatus)  := BindProc('PQtransactionStatus');
  Pointer(PQparameterStatus)    := BindProc('PQparameterStatus');
  Pointer(PQserverVersion)      := BindProc('PQserverVersion');
  Pointer(PQdb)                 := BindProc('PQdb');
  Pointer(PQerrorMessage)       := BindProc('PQerrorMessage');
  Pointer(PQsetClientEncoding)  := BindProc('PQsetClientEncoding');
  Pointer(PQsetNoticeProcessor) := BindProc('PQsetNoticeProcessor');

  Pointer(PQexec)               := BindProc('PQexec');
  Pointer(PQsendQuery)          := BindProc('PQsendQuery');
  Pointer(PQsetSingleRowMode)   := BindProc('PQsetSingleRowMode');
  Pointer(PQgetResult)          := BindProc('PQgetResult');
  Pointer(PQclear)              := BindProc('PQclear');
  Pointer(PQresultStatus)       := BindProc('PQresultStatus');
  Pointer(PQresStatus)          := BindProc('PQresStatus');
  Pointer(PQresultErrorMessage) := BindProc('PQresultErrorMessage');
  Pointer(PQresultErrorField)   := BindProc('PQresultErrorField');

  Pointer(PQntuples)            := BindProc('PQntuples');
  Pointer(PQnfields)            := BindProc('PQnfields');
  Pointer(PQfname)              := BindProc('PQfname');
  Pointer(PQftype)              := BindProc('PQftype');
  Pointer(PQfmod)               := BindProc('PQfmod');
  Pointer(PQfsize)              := BindProc('PQfsize');
  Pointer(PQfformat)            := BindProc('PQfformat');
  Pointer(PQgetvalue)           := BindProc('PQgetvalue');
  Pointer(PQgetlength)          := BindProc('PQgetlength');
  Pointer(PQgetisnull)          := BindProc('PQgetisnull');
  Pointer(PQcmdTuples)          := BindProc('PQcmdTuples');

  Pointer(PQgetCancel)          := BindProc('PQgetCancel');
  Pointer(PQfreeCancel)         := BindProc('PQfreeCancel');
  Pointer(PQcancel)             := BindProc('PQcancel');

  Pointer(PQescapeStringConn)   := BindProc('PQescapeStringConn');
  Pointer(PQescapeLiteral)      := BindProc('PQescapeLiteral', False);
  Pointer(PQescapeIdentifier)   := BindProc('PQescapeIdentifier', False);
  Pointer(PQunescapeBytea)      := BindProc('PQunescapeBytea', False);
  Pointer(PQfreemem)            := BindProc('PQfreemem');

  if GPqLoadError <> '' then
  begin
    UnloadLibPqLibrary;
    Exit;
  end;

  Result := True;
end;

procedure UnloadLibPqLibrary;
begin
  ResetProcPointers;
  if GPqHandle <> NilHandle then
  begin
    FreeLibrary(GPqHandle);
    GPqHandle := NilHandle;
  end;
end;

function IsLibPqLoaded: Boolean; inline;
begin
  Result := GPqHandle <> NilHandle;
end;

function GetLibPqLastLoadError: string;
begin
  Result := GPqLoadError;
end;

finalization
  UnloadLibPqLibrary;

end.

