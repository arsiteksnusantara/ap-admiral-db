unit uLibMariaDb;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, DynLibs, Windows, uAppConstants;

const
  // =========================================================================
  // 1. CLIENT FLAGS (mysql_real_connect)
  // =========================================================================
  CLIENT_LONG_PASSWORD    = $00000001;
  CLIENT_FOUND_ROWS       = $00000002;
  CLIENT_LONG_FLAG        = $00000004;
  CLIENT_CONNECT_WITH_DB  = $00000008;
  CLIENT_COMPRESS         = $00000020;
  CLIENT_LOCAL_FILES      = $00000080;
  CLIENT_PROTOCOL_41      = $00000200;
  CLIENT_SSL              = $00000800;
  CLIENT_TRANSACTIONS     = $00002000;
  CLIENT_MULTI_STATEMENTS = $00010000;
  CLIENT_MULTI_RESULTS    = $00020000;
  CLIENT_PS_MULTI_RESULTS = $00040000;

  // =========================================================================
  // 2. OPSI KONEKSI MARIADB CONNECTOR/C 3.x (mysql_options)
  // =========================================================================
  MYSQL_OPT_CONNECT_TIMEOUT      = 0;
  MYSQL_OPT_COMPRESS             = 1;
  MYSQL_INIT_COMMAND             = 3;
  MYSQL_SET_CHARSET_NAME         = 7;
  MYSQL_OPT_LOCAL_INFILE         = 8;
  MYSQL_OPT_READ_TIMEOUT         = 11;
  MYSQL_OPT_WRITE_TIMEOUT        = 12;
  MYSQL_OPT_RECONNECT            = 20;
  MYSQL_OPT_SSL_VERIFY_SERVER_CERT = 21;
  MYSQL_PLUGIN_DIR               = 22;
  MYSQL_DEFAULT_AUTH             = 23;
  MYSQL_OPT_SSL_KEY              = 25;
  MYSQL_OPT_SSL_CERT             = 26;
  MYSQL_OPT_SSL_CA               = 27;
  MYSQL_OPT_SSL_CAPATH           = 28;
  MYSQL_OPT_SSL_CIPHER           = 29;
  MYSQL_OPT_SSL_ENFORCE          = 38;

  // =========================================================================
  // 3. TIPE FIELD & FLAG KOLOM (enum_field_types)
  // =========================================================================
  MYSQL_TYPE_DECIMAL     = 0;
  MYSQL_TYPE_TINY        = 1;
  MYSQL_TYPE_SHORT       = 2;
  MYSQL_TYPE_LONG        = 3;
  MYSQL_TYPE_FLOAT       = 4;
  MYSQL_TYPE_DOUBLE      = 5;
  MYSQL_TYPE_NULL        = 6;
  MYSQL_TYPE_TIMESTAMP   = 7;
  MYSQL_TYPE_LONGLONG    = 8;
  MYSQL_TYPE_INT24       = 9;
  MYSQL_TYPE_DATE        = 10;
  MYSQL_TYPE_TIME        = 11;
  MYSQL_TYPE_DATETIME    = 12;
  MYSQL_TYPE_YEAR        = 13;
  MYSQL_TYPE_NEWDATE     = 14;
  MYSQL_TYPE_VARCHAR     = 15;
  MYSQL_TYPE_BIT         = 16;
  MYSQL_TYPE_JSON        = 245;
  MYSQL_TYPE_NEWDECIMAL  = 246;
  MYSQL_TYPE_ENUM        = 247;
  MYSQL_TYPE_SET         = 248;
  MYSQL_TYPE_TINY_BLOB   = 249;
  MYSQL_TYPE_MEDIUM_BLOB = 250;
  MYSQL_TYPE_LONG_BLOB   = 251;
  MYSQL_TYPE_BLOB        = 252;
  MYSQL_TYPE_VAR_STRING  = 253;
  MYSQL_TYPE_STRING      = 254;
  MYSQL_TYPE_GEOMETRY    = 255;

  MYSQL_NOT_NULL_FLAG       = $0001;
  MYSQL_PRI_KEY_FLAG        = $0002;
  MYSQL_UNIQUE_KEY_FLAG     = $0004;
  MYSQL_BLOB_FLAG           = $0010;
  MYSQL_UNSIGNED_FLAG       = $0020;
  MYSQL_BINARY_FLAG         = $0080;
  MYSQL_AUTO_INCREMENT_FLAG = $0200;

  // Penanda khusus return value my_ulonglong gagal
  MYSQL_COUNT_ERROR = QWord($FFFFFFFFFFFFFFFF);

type
  PMYSQL     = Pointer;
  PMYSQL_RES = Pointer;
  TMyBool    = ByteBool;
  TMyULong   = LongWord; // unsigned long pada Win64 (LLP64) berukuran 32-bit
  PMyULong   = ^TMyULong;
  TMyULongLong = QWord;

  // Array pointer string baris (MYSQL_ROW = char**)
  PMYSQL_ROW = ^PAnsiChar;

  // Layout alami struct st_mysql_field pada MariaDB Connector/C 3.x (Win64)
  PMYSQL_FIELD = ^TMYSQL_FIELD;
  TMYSQL_FIELD = record
    name: PAnsiChar;
    org_name: PAnsiChar;
    table: PAnsiChar;
    org_table: PAnsiChar;
    db: PAnsiChar;
    catalog: PAnsiChar;
    def: PAnsiChar;
    length: TMyULong;
    max_length: TMyULong;
    name_length: LongWord;
    org_name_length: LongWord;
    table_length: LongWord;
    org_table_length: LongWord;
    db_length: LongWord;
    catalog_length: LongWord;
    def_length: LongWord;
    flags: LongWord;
    decimals: LongWord;
    charsetnr: LongWord;
    field_type: LongInt;
    extension: Pointer;
  end;

  // =========================================================================
  // 4. DEKLARASI POINTER FUNGSI C-API LIBMARIADB.DLL (WIN64)
  // =========================================================================
  TMysqlGetClientInfo    = function: PAnsiChar; stdcall;
  TMysqlInit             = function(AMysql: PMYSQL): PMYSQL; stdcall;
  TMysqlOptions          = function(AMysql: PMYSQL; AOption: LongInt;
                             AArg: Pointer): LongInt; stdcall;
  TMysqlRealConnect      = function(AMysql: PMYSQL; AHost, AUser, APasswd, ADb: PAnsiChar;
                             APort: LongWord; AUnixSocket: PAnsiChar;
                             AClientFlag: TMyULong): PMYSQL; stdcall;
  TMysqlClose            = procedure(AMysql: PMYSQL); stdcall;
  TMysqlPing             = function(AMysql: PMYSQL): LongInt; stdcall;
  TMysqlSelectDb         = function(AMysql: PMYSQL; ADb: PAnsiChar): LongInt; stdcall;
  TMysqlSetCharSet       = function(AMysql: PMYSQL; ACsName: PAnsiChar): LongInt; stdcall;
  TMysqlGetServerInfo    = function(AMysql: PMYSQL): PAnsiChar; stdcall;
  TMysqlThreadId         = function(AMysql: PMYSQL): TMyULong; stdcall;
  TMysqlErrno            = function(AMysql: PMYSQL): LongWord; stdcall;
  TMysqlError            = function(AMysql: PMYSQL): PAnsiChar; stdcall;
  TMysqlSqlState         = function(AMysql: PMYSQL): PAnsiChar; stdcall;
  TMysqlWarningCount     = function(AMysql: PMYSQL): LongWord; stdcall;

  // Transaksi
  TMysqlAutoCommit       = function(AMysql: PMYSQL; AMode: TMyBool): TMyBool; stdcall;
  TMysqlCommit           = function(AMysql: PMYSQL): TMyBool; stdcall;
  TMysqlRollback         = function(AMysql: PMYSQL): TMyBool; stdcall;

  // Eksekusi & Result Set
  TMysqlRealQuery        = function(AMysql: PMYSQL; AStr: PAnsiChar;
                             ALength: TMyULong): LongInt; stdcall;
  TMysqlStoreResult      = function(AMysql: PMYSQL): PMYSQL_RES; stdcall;
  TMysqlUseResult        = function(AMysql: PMYSQL): PMYSQL_RES; stdcall;
  TMysqlFreeResult       = procedure(AResult: PMYSQL_RES); stdcall;
  TMysqlFieldCount       = function(AMysql: PMYSQL): LongWord; stdcall;
  TMysqlNumFields        = function(AResult: PMYSQL_RES): LongWord; stdcall;
  TMysqlNumRows          = function(AResult: PMYSQL_RES): TMyULongLong; stdcall;
  TMysqlAffectedRows     = function(AMysql: PMYSQL): TMyULongLong; stdcall;
  TMysqlInsertId         = function(AMysql: PMYSQL): TMyULongLong; stdcall;
  TMysqlFetchFields      = function(AResult: PMYSQL_RES): PMYSQL_FIELD; stdcall;
  TMysqlFetchFieldDirect = function(AResult: PMYSQL_RES;
                             AFieldNr: LongWord): PMYSQL_FIELD; stdcall;
  TMysqlFetchRow         = function(AResult: PMYSQL_RES): PMYSQL_ROW; stdcall;
  TMysqlFetchLengths     = function(AResult: PMYSQL_RES): PMyULong; stdcall;
  TMysqlMoreResults      = function(AMysql: PMYSQL): TMyBool; stdcall;
  TMysqlNextResult       = function(AMysql: PMYSQL): LongInt; stdcall;

  // Escaping & SSL
  TMysqlRealEscapeString = function(AMysql: PMYSQL; ATo, AFrom: PAnsiChar;
                             ALength: TMyULong): TMyULong; stdcall;
  TMysqlSslSet           = function(AMysql: PMYSQL; AKey, ACert, ACa,
                             ACaPath, ACipher: PAnsiChar): TMyBool; stdcall;

var
  mysql_get_client_info:    TMysqlGetClientInfo = nil;
  mysql_init:               TMysqlInit = nil;
  mysql_options:            TMysqlOptions = nil;
  mysql_real_connect:       TMysqlRealConnect = nil;
  mysql_close:              TMysqlClose = nil;
  mysql_ping:               TMysqlPing = nil;
  mysql_select_db:          TMysqlSelectDb = nil;
  mysql_set_character_set:  TMysqlSetCharSet = nil;
  mysql_get_server_info:    TMysqlGetServerInfo = nil;
  mysql_thread_id:          TMysqlThreadId = nil;
  mysql_errno:              TMysqlErrno = nil;
  mysql_error:              TMysqlError = nil;
  mysql_sqlstate:           TMysqlSqlState = nil;
  mysql_warning_count:      TMysqlWarningCount = nil;

  mysql_autocommit:         TMysqlAutoCommit = nil;
  mysql_commit:             TMysqlCommit = nil;
  mysql_rollback:           TMysqlRollback = nil;

  mysql_real_query:         TMysqlRealQuery = nil;
  mysql_store_result:       TMysqlStoreResult = nil;
  mysql_use_result:         TMysqlUseResult = nil;
  mysql_free_result:        TMysqlFreeResult = nil;
  mysql_field_count:        TMysqlFieldCount = nil;
  mysql_num_fields:         TMysqlNumFields = nil;
  mysql_num_rows:           TMysqlNumRows = nil;
  mysql_affected_rows:      TMysqlAffectedRows = nil;
  mysql_insert_id:          TMysqlInsertId = nil;
  mysql_fetch_fields:       TMysqlFetchFields = nil;
  mysql_fetch_field_direct: TMysqlFetchFieldDirect = nil;
  mysql_fetch_row:          TMysqlFetchRow = nil;
  mysql_fetch_lengths:      TMysqlFetchLengths = nil;
  mysql_more_results:       TMysqlMoreResults = nil;
  mysql_next_result:        TMysqlNextResult = nil;

  mysql_real_escape_string: TMysqlRealEscapeString = nil;
  mysql_ssl_set:            TMysqlSslSet = nil;

// Pemuatan dinamis libmariadb.dll (mendukung server MariaDB dan MySQL)
function LoadMariaDbLibrary(const ADllPath: string = ''): Boolean;
procedure UnloadMariaDbLibrary;
function IsMariaDbLoaded: Boolean; inline;
function GetMariaDbLastLoadError: string;

implementation

var
  GMariaHandle: TLibHandle = NilHandle;
  GMariaLoadError: string = '';

procedure ResetProcPointers; inline;
begin
  mysql_get_client_info    := nil;
  mysql_init               := nil;
  mysql_options            := nil;
  mysql_real_connect       := nil;
  mysql_close              := nil;
  mysql_ping               := nil;
  mysql_select_db          := nil;
  mysql_set_character_set  := nil;
  mysql_get_server_info    := nil;
  mysql_thread_id          := nil;
  mysql_errno              := nil;
  mysql_error              := nil;
  mysql_sqlstate           := nil;
  mysql_warning_count      := nil;

  mysql_autocommit         := nil;
  mysql_commit             := nil;
  mysql_rollback           := nil;

  mysql_real_query         := nil;
  mysql_store_result       := nil;
  mysql_use_result         := nil;
  mysql_free_result        := nil;
  mysql_field_count        := nil;
  mysql_num_fields         := nil;
  mysql_num_rows           := nil;
  mysql_affected_rows      := nil;
  mysql_insert_id          := nil;
  mysql_fetch_fields       := nil;
  mysql_fetch_field_direct := nil;
  mysql_fetch_row          := nil;
  mysql_fetch_lengths      := nil;
  mysql_more_results       := nil;
  mysql_next_result        := nil;

  mysql_real_escape_string := nil;
  mysql_ssl_set            := nil;
end;

function LoadMariaDbLibrary(const ADllPath: string): Boolean;
var
  TargetPath: string;

  function BindProc(const AName: PAnsiChar; ARequired: Boolean = True): Pointer;
  begin
    Result := GetProcedureAddress(GMariaHandle, AName);
    if (Result = nil) and ARequired and (GMariaLoadError = '') then
      GMariaLoadError := Format('Simbol %s tidak ditemukan pada %s.', [string(AName), TargetPath]);
  end;

begin
  if GMariaHandle <> NilHandle then
    Exit(True);

  Result := False;
  GMariaLoadError := '';

  if ADllPath <> '' then
    TargetPath := ADllPath
  else
    TargetPath := GetAppBaseDir + DLL_MARIADB;

  if not FileExists(TargetPath) then
  begin
    GMariaLoadError := 'File tidak ditemukan: ' + TargetPath;
    Exit;
  end;

  GMariaHandle := DynLibs.LoadLibrary(TargetPath);
  if GMariaHandle = NilHandle then
  begin
    GMariaLoadError := Format('Gagal memuat %s (WinError %d).', [TargetPath, GetLastError]);
    Exit;
  end;

  Pointer(mysql_get_client_info)    := BindProc('mysql_get_client_info');
  Pointer(mysql_init)               := BindProc('mysql_init');
  Pointer(mysql_options)            := BindProc('mysql_options');
  Pointer(mysql_real_connect)       := BindProc('mysql_real_connect');
  Pointer(mysql_close)              := BindProc('mysql_close');
  Pointer(mysql_ping)               := BindProc('mysql_ping');
  Pointer(mysql_select_db)          := BindProc('mysql_select_db');
  Pointer(mysql_set_character_set)  := BindProc('mysql_set_character_set');
  Pointer(mysql_get_server_info)    := BindProc('mysql_get_server_info');
  Pointer(mysql_thread_id)          := BindProc('mysql_thread_id');
  Pointer(mysql_errno)              := BindProc('mysql_errno');
  Pointer(mysql_error)              := BindProc('mysql_error');
  Pointer(mysql_sqlstate)           := BindProc('mysql_sqlstate');
  Pointer(mysql_warning_count)      := BindProc('mysql_warning_count');

  Pointer(mysql_autocommit)         := BindProc('mysql_autocommit');
  Pointer(mysql_commit)             := BindProc('mysql_commit');
  Pointer(mysql_rollback)           := BindProc('mysql_rollback');

  Pointer(mysql_real_query)         := BindProc('mysql_real_query');
  Pointer(mysql_store_result)       := BindProc('mysql_store_result');
  Pointer(mysql_use_result)         := BindProc('mysql_use_result');
  Pointer(mysql_free_result)        := BindProc('mysql_free_result');
  Pointer(mysql_field_count)        := BindProc('mysql_field_count');
  Pointer(mysql_num_fields)         := BindProc('mysql_num_fields');
  Pointer(mysql_num_rows)           := BindProc('mysql_num_rows');
  Pointer(mysql_affected_rows)      := BindProc('mysql_affected_rows');
  Pointer(mysql_insert_id)          := BindProc('mysql_insert_id');
  Pointer(mysql_fetch_fields)       := BindProc('mysql_fetch_fields');
  Pointer(mysql_fetch_field_direct) := BindProc('mysql_fetch_field_direct');
  Pointer(mysql_fetch_row)          := BindProc('mysql_fetch_row');
  Pointer(mysql_fetch_lengths)      := BindProc('mysql_fetch_lengths');
  Pointer(mysql_more_results)       := BindProc('mysql_more_results');
  Pointer(mysql_next_result)        := BindProc('mysql_next_result');

  Pointer(mysql_real_escape_string) := BindProc('mysql_real_escape_string');
  Pointer(mysql_ssl_set)            := BindProc('mysql_ssl_set', False);

  if GMariaLoadError <> '' then
  begin
    UnloadMariaDbLibrary;
    Exit;
  end;

  Result := True;
end;

procedure UnloadMariaDbLibrary;
begin
  ResetProcPointers;
  if GMariaHandle <> NilHandle then
  begin
    FreeLibrary(GMariaHandle);
    GMariaHandle := NilHandle;
  end;
end;

function IsMariaDbLoaded: Boolean; inline;
begin
  Result := GMariaHandle <> NilHandle;
end;

function GetMariaDbLastLoadError: string;
begin
  Result := GMariaLoadError;
end;

finalization
  UnloadMariaDbLibrary;

end.

