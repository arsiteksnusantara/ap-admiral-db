unit uDbInterfaces;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, uDbTypes;

type
  // =========================================================================
  // 1. STREAMING ROW READER (ZERO-OVERHEAD UNTUK EKSPOR CSV / DATA BESAR)
  // =========================================================================
  IDbRowStream = interface
    ['{9B4E1A20-3F81-4C12-9A11-001122334400}']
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
  // 2. RESULT SET TERINDEKS (UNTUK VIRTUAL DATA GRID & PAGINATION)
  // =========================================================================
  IDbResultSet = interface
    ['{9B4E1A20-3F81-4C12-9A11-001122334401}']
    function GetFieldCount: Integer;
    function GetFieldName(AIndex: Integer): string;
    function GetFieldType(AIndex: Integer): TDbFieldType;
    function GetRawFieldType(AIndex: Integer): string;
    function GetRowCount: Int64;
    function IsNull(ARow: Int64; ACol: Integer): Boolean;
    function GetString(ARow: Int64; ACol: Integer): string;
    function GetBytes(ARow: Int64; ACol: Integer): TBytes;
    procedure Clear;

    property FieldCount: Integer read GetFieldCount;
    property RowCount: Int64 read GetRowCount;
  end;

  // =========================================================================
  // 3. KONTRAK KONEKSI & EKSEKUSI DBMS (THREAD-SAFE & CANCELLABLE)
  // =========================================================================
  IDbConnection = interface
    ['{9B4E1A20-3F81-4C12-9A11-001122334402}']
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

    // Pembatalan kueri secara aman dari Main Thread (tombol Stop)
    procedure CancelCurrentQuery;

    // Kontrol transaksi manual (Begin TX / Commit / Rollback)
    procedure BeginTransaction;
    procedure CommitTransaction;
    procedure RollbackTransaction;
    function InTransaction: Boolean;

    // Mengambil dan mengosongkan antrean warning/notice dari server
    function PopServerMessages: TStringArray;

    property Connected: Boolean read IsConnected;
    property EngineType: TDbEngineType read GetEngineType;
  end;

  // =========================================================================
  // 4. KONTRAK DIALEK SQL, INSPEKSI METADATA & GENERATOR DDL
  // =========================================================================
  IDbDialect = interface
    ['{9B4E1A20-3F81-4C12-9A11-001122334403}']
    function GetEngineType: TDbEngineType;

    // Quoting & escaping spesifik engine (`ident` vs "ident")
    function QuoteIdent(const AIdent: string): string;
    function EscapeLiteral(const AValue: string): string;

    // Pembangun kueri standar lintas DBMS
    function BuildPagedSelect(const ASchema, ATable, AWhere, AOrderBy: string;
      ALimit, AOffset: Int64): string;
    function BuildCountQuery(const ASchema, ATable, AWhere: string): string;
    function BuildExplainQuery(const ASql: string): string;

    // Inspeksi metadata untuk Object Explorer, Object Info & Auto-Complete
    function ListDatabases(const AConn: IDbConnection): TStringArray;
    function ListSchemas(const AConn: IDbConnection): TStringArray;
    function ListTables(const AConn: IDbConnection;
      const ASchema: string): TTableMetaArray;
    function ListViews(const AConn: IDbConnection;
      const ASchema: string): TStringArray;
    function ListFunctions(const AConn: IDbConnection;
      const ASchema: string): TStringArray;
    function GetTableInfo(const AConn: IDbConnection;
      const ASchema, ATable: string): TTableMeta;
    function DescribeTable(const AConn: IDbConnection;
      const ASchema, ATable: string): TTableDef;

    // Generator DDL untuk Visual Table Designer & Structure Sync
    function GenerateCreateTableDDL(const ATableDef: TTableDef): string;
    function GenerateAlterTableDDL(const AOldDef,
      ANewDef: TTableDef): TStringArray;
  end;

implementation

end.

