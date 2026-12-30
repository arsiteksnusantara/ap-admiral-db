unit uLibSqlite3;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, DynLibs, Windows, uAppConstants;

const
  // =========================================================================
  // 1. KODE HASIL SQLITE3
  // =========================================================================
  SQLITE_OK         = 0;
  SQLITE_ERROR      = 1;
  SQLITE_INTERNAL   = 2;
  SQLITE_PERM       = 3;
  SQLITE_ABORT      = 4;
  SQLITE_BUSY       = 5;
  SQLITE_LOCKED     = 6;
  SQLITE_NOMEM      = 7;
  SQLITE_READONLY   = 8;
  SQLITE_INTERRUPT  = 9;
  SQLITE_IOERR      = 10;
  SQLITE_CORRUPT    = 11;
  SQLITE_NOTFOUND   = 12;
  SQLITE_FULL       = 13;
  SQLITE_CANTOPEN   = 14;
  SQLITE_PROTOCOL   = 15;
  SQLITE_CONSTRAINT = 19;
  SQLITE_MISMATCH   = 20;
  SQLITE_MISUSE     = 21;
  SQLITE_ROW        = 100;
  SQLITE_DONE       = 101;

  // =========================================================================
  // 2. FLAG PEMBUKAAN DATABASE (sqlite3_open_v2)
  // =========================================================================
  SQLITE_OPEN_READONLY     = $00000001;
  SQLITE_OPEN_READWRITE    = $00000002;
  SQLITE_OPEN_CREATE       = $00000004;
  SQLITE_OPEN_URI          = $00000040;
  SQLITE_OPEN_MEMORY       = $00000080;
  SQLITE_OPEN_NOMUTEX      = $00008000;
  SQLITE_OPEN_FULLMUTEX    = $00010000;
  SQLITE_OPEN_SHAREDCACHE  = $00020000;
  SQLITE_OPEN_PRIVATECACHE = $00040000;

  // =========================================================================
  // 3. TIPE DATA FUNDAMENTAL KOLOM SQLITE3
  // =========================================================================
  SQLITE_INTEGER = 1;
  SQLITE_FLOAT   = 2;
  SQLITE_TEXT    = 3;
  SQLITE_BLOB    = 4;
  SQLITE_NULL    = 5;

type
  PSQLite3      = Pointer;
  PPSQLite3     = ^PSQLite3;
  PSQLite3Stmt  = Pointer;
  PPSQLite3Stmt = ^PSQLite3Stmt;

  TSQLite3Destructor = procedure(AData: Pointer); cdecl;
  TSQLite3ExecCallback = function(AArg: Pointer; AColCount: LongInt;
    AColValues: PPAnsiChar; AColNames: PPAnsiChar): LongInt; cdecl;

  // =========================================================================
  // 4. DEKLARASI POINTER FUNGSI C-API SQLITE3 (WIN64 CDECL)
  // =========================================================================
  TSqlite3LibVersion       = function: PAnsiChar; cdecl;
  TSqlite3OpenV2           = function(AFilename: PAnsiChar; ppDb: PPSQLite3;
                               AFlags: LongInt; AVfs: PAnsiChar): LongInt; cdecl;
  TSqlite3Close            = function(ADb: PSQLite3): LongInt; cdecl;
  TSqlite3CloseV2          = function(ADb: PSQLite3): LongInt; cdecl;
  TSqlite3BusyTimeout      = function(ADb: PSQLite3; AMs: LongInt): LongInt; cdecl;
  TSqlite3Exec             = function(ADb: PSQLite3; ASql: PAnsiChar;
                               ACallback: TSQLite3ExecCallback; AArg: Pointer;
                               AErrMsg: PPAnsiChar): LongInt; cdecl;
  TSqlite3Free             = procedure(APtr: Pointer); cdecl;
  TSqlite3Interrupt        = procedure(ADb: PSQLite3); cdecl;
  TSqlite3GetAutocommit    = function(ADb: PSQLite3): LongInt; cdecl;
  TSqlite3Changes          = function(ADb: PSQLite3): LongInt; cdecl;
  TSqlite3LastInsertRowId  = function(ADb: PSQLite3): Int64; cdecl;
  TSqlite3ErrCode          = function(ADb: PSQLite3): LongInt; cdecl;
  TSqlite3ExtendedErrCode  = function(ADb: PSQLite3): LongInt; cdecl;
  TSqlite3ErrMsg           = function(ADb: PSQLite3): PAnsiChar; cdecl;

  // Statement lifecycle
  TSqlite3PrepareV2        = function(ADb: PSQLite3; ASql: PAnsiChar;
                               ANByte: LongInt; ppStmt: PPSQLite3Stmt;
                               pzTail: PPAnsiChar): LongInt; cdecl;
  TSqlite3Step             = function(AStmt: PSQLite3Stmt): LongInt; cdecl;
  TSqlite3Reset            = function(AStmt: PSQLite3Stmt): LongInt; cdecl;
  TSqlite3ClearBindings    = function(AStmt: PSQLite3Stmt): LongInt; cdecl;
  TSqlite3Finalize         = function(AStmt: PSQLite3Stmt): LongInt; cdecl;

  // Parameter binding (1-based index)
  TSqlite3BindNull         = function(AStmt: PSQLite3Stmt; AIdx: LongInt): LongInt; cdecl;
  TSqlite3BindInt          = function(AStmt: PSQLite3Stmt; AIdx, AVal: LongInt): LongInt; cdecl;
  TSqlite3BindInt64        = function(AStmt: PSQLite3Stmt; AIdx: LongInt; AVal: Int64): LongInt; cdecl;
  TSqlite3BindDouble       = function(AStmt: PSQLite3Stmt; AIdx: LongInt; AVal: Double): LongInt; cdecl;
  TSqlite3BindText         = function(AStmt: PSQLite3Stmt; AIdx: LongInt;
                               AText: PAnsiChar; ANBytes: LongInt;
                               ADestructor: TSQLite3Destructor): LongInt; cdecl;
  TSqlite3BindBlob         = function(AStmt: PSQLite3Stmt; AIdx: LongInt;
                               ABlob: Pointer; ANBytes: LongInt;
                               ADestructor: TSQLite3Destructor): LongInt; cdecl;

  // Column readers (0-based index)
  TSqlite3ColumnCount      = function(AStmt: PSQLite3Stmt): LongInt; cdecl;
  TSqlite3ColumnName       = function(AStmt: PSQLite3Stmt; ACol: LongInt): PAnsiChar; cdecl;
  TSqlite3ColumnDeclType   = function(AStmt: PSQLite3Stmt; ACol: LongInt): PAnsiChar; cdecl;
  TSqlite3ColumnType       = function(AStmt: PSQLite3Stmt; ACol: LongInt): LongInt; cdecl;
  TSqlite3ColumnBytes      = function(AStmt: PSQLite3Stmt; ACol: LongInt): LongInt; cdecl;
  TSqlite3ColumnText       = function(AStmt: PSQLite3Stmt; ACol: LongInt): PAnsiChar; cdecl;
  TSqlite3ColumnBlob       = function(AStmt: PSQLite3Stmt; ACol: LongInt): Pointer; cdecl;
  TSqlite3ColumnInt        = function(AStmt: PSQLite3Stmt; ACol: LongInt): LongInt; cdecl;
  TSqlite3ColumnInt64      = function(AStmt: PSQLite3Stmt; ACol: LongInt): Int64; cdecl;
  TSqlite3ColumnDouble     = function(AStmt: PSQLite3Stmt; ACol: LongInt): Double; cdecl;

var
  // Nilai sentinel destructor untuk bind_text / bind_blob
  SQLITE_STATIC:             TSQLite3Destructor = nil;
  SQLITE_TRANSIENT:          TSQLite3Destructor = nil;

  sqlite3_libversion:        TSqlite3LibVersion = nil;
  sqlite3_open_v2:           TSqlite3OpenV2 = nil;
  sqlite3_close:             TSqlite3Close = nil;
  sqlite3_close_v2:          TSqlite3CloseV2 = nil;
  sqlite3_busy_timeout:      TSqlite3BusyTimeout = nil;
  sqlite3_exec:              TSqlite3Exec = nil;
  sqlite3_free:              TSqlite3Free = nil;
  sqlite3_interrupt:         TSqlite3Interrupt = nil;
  sqlite3_get_autocommit:    TSqlite3GetAutocommit = nil;
  sqlite3_changes:           TSqlite3Changes = nil;
  sqlite3_last_insert_rowid: TSqlite3LastInsertRowId = nil;
  sqlite3_errcode:           TSqlite3ErrCode = nil;
  sqlite3_extended_errcode:  TSqlite3ExtendedErrCode = nil;
  sqlite3_errmsg:            TSqlite3ErrMsg = nil;

  sqlite3_prepare_v2:        TSqlite3PrepareV2 = nil;
  sqlite3_step:              TSqlite3Step = nil;
  sqlite3_reset:             TSqlite3Reset = nil;
  sqlite3_clear_bindings:    TSqlite3ClearBindings = nil;
  sqlite3_finalize:          TSqlite3Finalize = nil;

  sqlite3_bind_null:         TSqlite3BindNull = nil;
  sqlite3_bind_int:          TSqlite3BindInt = nil;
  sqlite3_bind_int64:        TSqlite3BindInt64 = nil;
  sqlite3_bind_double:       TSqlite3BindDouble = nil;
  sqlite3_bind_text:         TSqlite3BindText = nil;
  sqlite3_bind_blob:         TSqlite3BindBlob = nil;

  sqlite3_column_count:      TSqlite3ColumnCount = nil;
  sqlite3_column_name:       TSqlite3ColumnName = nil;
  sqlite3_column_decltype:   TSqlite3ColumnDeclType = nil;
  sqlite3_column_type:       TSqlite3ColumnType = nil;
  sqlite3_column_bytes:      TSqlite3ColumnBytes = nil;
  sqlite3_column_text:       TSqlite3ColumnText = nil;
  sqlite3_column_blob:       TSqlite3ColumnBlob = nil;
  sqlite3_column_int:        TSqlite3ColumnInt = nil;
  sqlite3_column_int64:      TSqlite3ColumnInt64 = nil;
  sqlite3_column_double:     TSqlite3ColumnDouble = nil;

// Pemuatan dinamis sqlite3.dll (Win64)
function LoadSqlite3Library(const ADllPath: string = ''): Boolean;
procedure UnloadSqlite3Library;
function IsSqlite3Loaded: Boolean; inline;
function GetSqlite3LastLoadError: string;

implementation

var
  GSqliteHandle: TLibHandle = NilHandle;
  GSqliteLoadError: string = '';

procedure ResetProcPointers; inline;
begin
  sqlite3_libversion        := nil;
  sqlite3_open_v2           := nil;
  sqlite3_close             := nil;
  sqlite3_close_v2          := nil;
  sqlite3_busy_timeout      := nil;
  sqlite3_exec              := nil;
  sqlite3_free              := nil;
  sqlite3_interrupt         := nil;
  sqlite3_get_autocommit    := nil;
  sqlite3_changes           := nil;
  sqlite3_last_insert_rowid := nil;
  sqlite3_errcode           := nil;
  sqlite3_extended_errcode  := nil;
  sqlite3_errmsg            := nil;

  sqlite3_prepare_v2        := nil;
  sqlite3_step              := nil;
  sqlite3_reset             := nil;
  sqlite3_clear_bindings    := nil;
  sqlite3_finalize          := nil;

  sqlite3_bind_null         := nil;
  sqlite3_bind_int          := nil;
  sqlite3_bind_int64        := nil;
  sqlite3_bind_double       := nil;
  sqlite3_bind_text         := nil;
  sqlite3_bind_blob         := nil;

  sqlite3_column_count      := nil;
  sqlite3_column_name       := nil;
  sqlite3_column_decltype   := nil;
  sqlite3_column_type       := nil;
  sqlite3_column_bytes      := nil;
  sqlite3_column_text       := nil;
  sqlite3_column_blob       := nil;
  sqlite3_column_int        := nil;
  sqlite3_column_int64      := nil;
  sqlite3_column_double     := nil;
end;

function LoadSqlite3Library(const ADllPath: string): Boolean;
var
  TargetPath: string;

  function BindProc(const AName: PAnsiChar; ARequired: Boolean = True): Pointer;
  begin
    Result := DynLibs.GetProcedureAddress(GSqliteHandle, AName);
    if (Result = nil) and ARequired and (GSqliteLoadError = '') then
      GSqliteLoadError := Format('Simbol %s tidak ditemukan pada %s.', [string(AName), TargetPath]);
  end;

begin
  if GSqliteHandle <> NilHandle then
    Exit(True);

  Result := False;
  GSqliteLoadError := '';

  if ADllPath <> '' then
    TargetPath := ADllPath
  else
    TargetPath := GetAppBaseDir + DLL_SQLITE3;

  if not FileExists(TargetPath) then
  begin
    GSqliteLoadError := 'File tidak ditemukan: ' + TargetPath;
    Exit;
  end;

  GSqliteHandle := DynLibs.LoadLibrary(TargetPath);
  if GSqliteHandle = NilHandle then
  begin
    GSqliteLoadError := Format('Gagal memuat %s (WinError %d).', [TargetPath, Windows.GetLastError]);
    Exit;
  end;

  Pointer(sqlite3_libversion)        := BindProc('sqlite3_libversion');
  Pointer(sqlite3_open_v2)           := BindProc('sqlite3_open_v2');
  Pointer(sqlite3_close)             := BindProc('sqlite3_close');
  Pointer(sqlite3_close_v2)          := BindProc('sqlite3_close_v2', False);
  Pointer(sqlite3_busy_timeout)      := BindProc('sqlite3_busy_timeout');
  Pointer(sqlite3_exec)              := BindProc('sqlite3_exec');
  Pointer(sqlite3_free)              := BindProc('sqlite3_free');
  Pointer(sqlite3_interrupt)         := BindProc('sqlite3_interrupt');
  Pointer(sqlite3_get_autocommit)    := BindProc('sqlite3_get_autocommit');
  Pointer(sqlite3_changes)           := BindProc('sqlite3_changes');
  Pointer(sqlite3_last_insert_rowid) := BindProc('sqlite3_last_insert_rowid');
  Pointer(sqlite3_errcode)           := BindProc('sqlite3_errcode');
  Pointer(sqlite3_extended_errcode)  := BindProc('sqlite3_extended_errcode', False);
  Pointer(sqlite3_errmsg)            := BindProc('sqlite3_errmsg');

  Pointer(sqlite3_prepare_v2)        := BindProc('sqlite3_prepare_v2');
  Pointer(sqlite3_step)              := BindProc('sqlite3_step');
  Pointer(sqlite3_reset)             := BindProc('sqlite3_reset');
  Pointer(sqlite3_clear_bindings)    := BindProc('sqlite3_clear_bindings');
  Pointer(sqlite3_finalize)          := BindProc('sqlite3_finalize');

  Pointer(sqlite3_bind_null)         := BindProc('sqlite3_bind_null');
  Pointer(sqlite3_bind_int)          := BindProc('sqlite3_bind_int');
  Pointer(sqlite3_bind_int64)        := BindProc('sqlite3_bind_int64');
  Pointer(sqlite3_bind_double)       := BindProc('sqlite3_bind_double');
  Pointer(sqlite3_bind_text)         := BindProc('sqlite3_bind_text');
  Pointer(sqlite3_bind_blob)         := BindProc('sqlite3_bind_blob');

  Pointer(sqlite3_column_count)      := BindProc('sqlite3_column_count');
  Pointer(sqlite3_column_name)       := BindProc('sqlite3_column_name');
  Pointer(sqlite3_column_decltype)   := BindProc('sqlite3_column_decltype');
  Pointer(sqlite3_column_type)       := BindProc('sqlite3_column_type');
  Pointer(sqlite3_column_bytes)      := BindProc('sqlite3_column_bytes');
  Pointer(sqlite3_column_text)       := BindProc('sqlite3_column_text');
  Pointer(sqlite3_column_blob)       := BindProc('sqlite3_column_blob');
  Pointer(sqlite3_column_int)        := BindProc('sqlite3_column_int');
  Pointer(sqlite3_column_int64)      := BindProc('sqlite3_column_int64');
  Pointer(sqlite3_column_double)     := BindProc('sqlite3_column_double');

  // Fallback jika sqlite3.dll versi lama tidak mengekspor sqlite3_close_v2
  if sqlite3_close_v2 = nil then
    sqlite3_close_v2 := sqlite3_close;

  if GSqliteLoadError <> '' then
  begin
    UnloadSqlite3Library;
    Exit;
  end;

  Result := True;
end;

procedure UnloadSqlite3Library;
begin
  ResetProcPointers;
  if GSqliteHandle <> NilHandle then
  begin
    DynLibs.FreeLibrary(GSqliteHandle);
    GSqliteHandle := NilHandle;
  end;
end;

function IsSqlite3Loaded: Boolean; inline;
begin
  Result := GSqliteHandle <> NilHandle;
end;

function GetSqlite3LastLoadError: string;
begin
  Result := GSqliteLoadError;
end;

initialization
  Pointer(SQLITE_STATIC)    := nil;
  Pointer(SQLITE_TRANSIENT) := Pointer(PtrInt(-1));

finalization
  UnloadSqlite3Library;

end.
