unit uDbTypes;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, uAppConstants;

type
  // =========================================================================
  // 1. ENUMERASI INTI DBMS & LINGKUNGAN
  // =========================================================================
  TDbEngineType = (
    deSQLite,
    deMySQL,
    deMariaDB,
    dePostgreSQL
  );

  TDbEnvType = (
    envDev,
    envStaging,
    envProduction
  );

  TDbFieldType = (
    ftUnknown,
    ftInteger,
    ftBigInt,
    ftFloat,
    ftDecimal,
    ftString,
    ftText,
    ftBoolean,
    ftDate,
    ftTime,
    ftDateTime,
    ftJson,
    ftBlob,
    ftUuid
  );

  TDbObjectKind = (
    okConnection,
    okDatabase,
    okSchema,
    okVirtualGroup,
    okTable,
    okView,
    okFunction,
    okIndex,
    okTrigger
  );

  TSafetyRiskLevel = (
    srNone,
    srWarnNoWhere,       // UPDATE/DELETE tanpa klausa WHERE
    srDangerDestructive  // DROP / TRUNCATE / ALTER destruktif
  );

  // =========================================================================
  // 2. KONFIGURASI KONEKSI & SSH TUNNEL
  // =========================================================================
  TSshConfig = record
    Enabled: Boolean;
    Host: string;
    Port: Word;
    Username: string;
    PrivateKeyPath: string;
    LocalBindPort: Word; // 0 = otomatis pilih port lokal yang kosong
    UsePassword: Boolean;
  end;

  TConnProfile = record
    Id: string;              // UUID unik untuk referensi Workspace DB & WinCredVault
    Name: string;            // Nama tampilan (mis. prod_ecommerce)
    Engine: TDbEngineType;
    EnvType: TDbEnvType;
    TabColor: Cardinal;      // COLORREF ($00BBGGRR), bebas ketergantungan LCL Graphics
    Host: string;            // Hostname/IP atau path file .db untuk SQLite
    Port: Word;
    Database: string;
    Schema: string;          // Default 'public' untuk PostgreSQL
    Username: string;
    UseSSL: Boolean;
    SSLMode: string;         // mis. 'disable', 'prefer', 'require', 'verify-full'
    TimeoutSec: Integer;
    Ssh: TSshConfig;
    Notes: string;
    // Password tidak pernah disimpan ke disk; hanya dipakai sementara di RAM saat runtime
    TransientPassword: string;
    TransientSshPass: string;
  end;
  TConnProfileArray = array of TConnProfile;

  // =========================================================================
  // 3. METADATA SKEMA & OBJEK DATABASE
  // =========================================================================
  TColumnMeta = record
    Name: string;
    RawTypeName: string;     // Tipe asli DBMS (mis. varchar(255), numeric(12,2))
    FieldType: TDbFieldType;
    Length: Integer;
    Precision: Integer;
    Scale: Integer;
    IsNullable: Boolean;
    IsPrimaryKey: Boolean;
    IsAutoIncrement: Boolean;
    DefaultValue: string;
    Comment: string;
  end;
  TColumnMetaArray = array of TColumnMeta;

  TIndexMeta = record
    Name: string;
    Columns: TStringArray;
    IsUnique: Boolean;
    IsPrimary: Boolean;
    IndexType: string;       // BTREE, HASH, GIN, dll.
  end;
  TIndexMetaArray = array of TIndexMeta;

  TForeignKeyMeta = record
    Name: string;
    Columns: TStringArray;
    RefSchema: string;
    RefTable: string;
    RefColumns: TStringArray;
    OnUpdate: string;
    OnDelete: string;
  end;
  TForeignKeyMetaArray = array of TForeignKeyMeta;

  // Selaras dengan panel kanan "Object Info" pada desain GUI
  TTableMeta = record
    Schema: string;
    Name: string;
    Engine: string;          // InnoDB, PostgreSQL 16, SQLite, dll.
    Owner: string;
    EstRows: Int64;
    TableSizeBytes: Int64;
    IndexSizeBytes: Int64;
    Tablespace: string;
    PrimaryKey: string;
    Comment: string;
    IsView: Boolean;
  end;
  TTableMetaArray = array of TTableMeta;

  TTableDef = record
    Meta: TTableMeta;
    Columns: TColumnMetaArray;
    Indexes: TIndexMetaArray;
    ForeignKeys: TForeignKeyMetaArray;
  end;

  // =========================================================================
  // 4. STRUKTUR WORKSPACE LOKAL (VIRTUAL GROUP, HISTORY, SNIPPETS)
  // =========================================================================
  TVirtualGroup = record
    Id: Int64;
    ConnectionId: string;
    Name: string;
    SortOrder: Integer;
  end;
  TVirtualGroupArray = array of TVirtualGroup;

  TVirtualGroupItem = record
    GroupId: Int64;
    ObjectName: string;
    ObjectKind: TDbObjectKind;
  end;
  TVirtualGroupItemArray = array of TVirtualGroupItem;

  TQueryHistoryItem = record
    Id: Int64;
    ConnectionId: string;
    DatabaseName: string;
    SqlText: string;
    ExecutedAt: string;
    ElapsedMs: Double;
    AffectedRows: Int64;
    Success: Boolean;
    ErrorMessage: string;
  end;
  TQueryHistoryArray = array of TQueryHistoryItem;

  // =========================================================================
  // 5. LAPORAN EKSEKUSI SCRIPT & SAFETY GUARD
  // =========================================================================
  TScriptStatementResult = record
    StatementIndex: Integer;
    StartLine: Integer;      // Baris awal statement (1-based) relatif terhadap SQL
    EndLine: Integer;        // Baris akhir statement (1-based) relatif terhadap SQL
    SqlPreview: string;
    Success: Boolean;
    AffectedRows: Int64;
    ElapsedMs: Double;
    ErrorMessage: string;
  end;

  TScriptExecutionReport = record
    TotalStatements: Integer;
    SucceededCount: Integer;
    FailedCount: Integer;
    TotalElapsedMs: Double;
    AbortedOnError: Boolean;
    FirstErrorLine: Integer; // 0 jika tidak ada error, >= 1 untuk highlight baris error
    Items: array of TScriptStatementResult;
  end;

  TSafetyCheckResult = record
    RiskLevel: TSafetyRiskLevel;
    MatchedKeyword: string;
    Reason: string;
    RequiresDbNameConfirmation: Boolean;
  end;

  // =========================================================================
  // 6. EXCEPTION KHUSUS DATABASE
  // =========================================================================
  EDbException = class(Exception)
  private
    FErrorCode: Integer;
    FSqlState: string;
  public
    constructor CreateDb(const AMsg: string; AErrorCode: Integer = 0;
      const ASqlState: string = '');
    property ErrorCode: Integer read FErrorCode;
    property SqlState: string read FSqlState;
  end;

// =========================================================================
// FUNGSI BANTU KONVERSI & UTILITAS RINGAN
// =========================================================================
function DbEngineToStr(AEngine: TDbEngineType): string;
function StrToDbEngine(const AValue: string): TDbEngineType;
function DbEnvToStr(AEnv: TDbEnvType): string;
function StrToDbEnv(const AValue: string): TDbEnvType;
function GetDefaultPortForEngine(AEngine: TDbEngineType): Word; inline;
function GetDefaultColorForEnv(AEnv: TDbEnvType): Cardinal; inline;
function InitDefaultConnProfile(AEngine: TDbEngineType): TConnProfile;
function FormatByteSize(ABytes: Int64): string;

implementation

{ EDbException }

constructor EDbException.CreateDb(const AMsg: string; AErrorCode: Integer;
  const ASqlState: string);
begin
  inherited Create(AMsg);
  FErrorCode := AErrorCode;
  FSqlState := ASqlState;
end;

{ Helper Functions }

function DbEngineToStr(AEngine: TDbEngineType): string;
begin
  case AEngine of
    deSQLite:     Result := 'SQLite';
    deMySQL:      Result := 'MySQL';
    deMariaDB:    Result := 'MariaDB';
    dePostgreSQL: Result := 'PostgreSQL';
  else
    Result := 'Unknown';
  end;
end;

function StrToDbEngine(const AValue: string): TDbEngineType;
var
  S: string;
begin
  S := LowerCase(Trim(AValue));
  if S = 'sqlite' then
    Result := deSQLite
  else if S = 'mysql' then
    Result := deMySQL
  else if S = 'mariadb' then
    Result := deMariaDB
  else if (S = 'postgresql') or (S = 'postgres') or (S = 'pg') then
    Result := dePostgreSQL
  else
    Result := deSQLite;
end;

function DbEnvToStr(AEnv: TDbEnvType): string;
begin
  case AEnv of
    envDev:        Result := 'dev';
    envStaging:    Result := 'staging';
    envProduction: Result := 'production';
  else
    Result := 'dev';
  end;
end;

function StrToDbEnv(const AValue: string): TDbEnvType;
var
  S: string;
begin
  S := LowerCase(Trim(AValue));
  if (S = 'production') or (S = 'prod') then
    Result := envProduction
  else if (S = 'staging') or (S = 'stg') then
    Result := envStaging
  else
    Result := envDev;
end;

function GetDefaultPortForEngine(AEngine: TDbEngineType): Word; inline;
begin
  case AEngine of
    deSQLite:     Result := DEFAULT_PORT_SQLITE;
    deMySQL:      Result := DEFAULT_PORT_MYSQL;
    deMariaDB:    Result := DEFAULT_PORT_MARIADB;
    dePostgreSQL: Result := DEFAULT_PORT_POSTGRES;
  else
    Result := 0;
  end;
end;

function GetDefaultColorForEnv(AEnv: TDbEnvType): Cardinal; inline;
begin
  case AEnv of
    envProduction: Result := CLR_ENV_PROD;
    envStaging:    Result := CLR_ENV_STAGING;
    envDev:        Result := CLR_ENV_DEV;
  else
    Result := CLR_ENV_DEV;
  end;
end;

function InitDefaultConnProfile(AEngine: TDbEngineType): TConnProfile;
begin
  Result := Default(TConnProfile);
  Result.Engine := AEngine;
  Result.EnvType := envDev;
  Result.TabColor := GetDefaultColorForEnv(envDev);
  Result.Port := GetDefaultPortForEngine(AEngine);
  Result.TimeoutSec := DEFAULT_QUERY_TIMEOUT_SEC;
  Result.Ssh.Port := DEFAULT_PORT_SSH;

  if AEngine <> deSQLite then
    Result.Host := '127.0.0.1';

  if AEngine = dePostgreSQL then
  begin
    Result.Schema := 'public';
    Result.SSLMode := 'prefer';
  end;
end;

function FormatByteSize(ABytes: Int64): string;
const
  KB = 1024.0;
  MB = 1024.0 * 1024.0;
  GB = 1024.0 * 1024.0 * 1024.0;
begin
  if ABytes < 0 then
    Exit('N/A');
  if ABytes >= GB then
    Result := Format('%.2f GB', [ABytes / GB])
  else if ABytes >= MB then
    Result := Format('%.1f MB', [ABytes / MB])
  else if ABytes >= KB then
    Result := Format('%.1f KB', [ABytes / KB])
  else
    Result := Format('%d B', [ABytes]);
end;

end.
