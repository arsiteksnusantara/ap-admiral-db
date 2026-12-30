unit uDialectMariaDb;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, uDbTypes, uDbInterfaces, uDialectMysql;

type
  // =========================================================================
  // DIALEK MARIADB (PURE FPC, ZERO LCL)
  // Mewarisi TMysqlDialect dengan dukungan fitur spesifik MariaDB:
  // idempotent ALTER DDL (IF [NOT] EXISTS) dan inspeksi SEQUENCE
  // =========================================================================
  TMariaDbDialect = class(TMysqlDialect)
  public
    constructor Create;

    function GetEngineType: TDbEngineType; override;

    // Fitur spesifik MariaDB 10.3+: daftar objek SEQUENCE pada skema aktif
    function ListSequences(const AConn: IDbConnection;
      const ASchema: string): TStringArray;

    // Override ALTER DDL memanfaatkan klausa IF [NOT] EXISTS bawaan MariaDB
    function GenerateAlterTableDDL(const AOldDef,
      ANewDef: TTableDef): TStringArray; override;
  end;

implementation

{ TMariaDbDialect }

constructor TMariaDbDialect.Create;
begin
  inherited Create(deMariaDB);
end;

function TMariaDbDialect.GetEngineType: TDbEngineType;
begin
  Result := deMariaDB;
end;

function TMariaDbDialect.ListSequences(const AConn: IDbConnection;
  const ASchema: string): TStringArray;
var
  EffSchema, Sql: string;
begin
  Result := nil;
  if (AConn = nil) or (not AConn.IsConnected) then
    Exit;

  EffSchema := Trim(ASchema);
  if EffSchema = '' then
    EffSchema := Trim(AConn.GetCurrentDatabase);
  if EffSchema = '' then
    Exit;

  Sql := Format(
    'SELECT TABLE_NAME FROM information_schema.TABLES ' +
    'WHERE TABLE_SCHEMA = %s AND TABLE_TYPE = ''SEQUENCE'' ' +
    'ORDER BY TABLE_NAME ASC;',
    [EscapeLiteral(EffSchema)]
  );
  Result := ExecSingleColumnList(AConn, Sql);
end;

function TMariaDbDialect.GenerateAlterTableDDL(const AOldDef,
  ANewDef: TTableDef): TStringArray;
var
  TableRef, AlterClause: string;
  I, OldIdx, NewIdx, Count: Integer;

  procedure PushStmt(const ASql: string);
  begin
    if Trim(ASql) = '' then
      Exit;
    SetLength(Result, Count + 1);
    Result[Count] := ASql;
    Inc(Count);
  end;

begin
  Result := nil;
  Count := 0;
  TableRef := QuoteQualifiedName(ANewDef.Meta.Schema, ANewDef.Meta.Name);

  // 1. Rename tabel jika nama berubah
  if (Trim(AOldDef.Meta.Name) <> '') and (not SameText(AOldDef.Meta.Name, ANewDef.Meta.Name)) then
  begin
    PushStmt(Format('ALTER TABLE %s RENAME TO %s;', [
      QuoteQualifiedName(AOldDef.Meta.Schema, AOldDef.Meta.Name),
      QuoteIdent(ANewDef.Meta.Name)
    ]));
  end;

  // 2. Penambahan & modifikasi kolom (aman dengan IF NOT EXISTS khas MariaDB)
  for I := 0 to High(ANewDef.Columns) do
  begin
    OldIdx := FindColumnIndex(AOldDef.Columns, ANewDef.Columns[I].Name);
    if OldIdx < 0 then
      PushStmt(Format('ALTER TABLE %s ADD COLUMN IF NOT EXISTS %s;', [
        TableRef, BuildColumnDefinition(ANewDef.Columns[I])
      ]))
    else if not ColumnSignatureEquals(AOldDef.Columns[OldIdx], ANewDef.Columns[I]) then
    begin
      AlterClause := BuildAlterColumnClause(AOldDef.Columns[OldIdx], ANewDef.Columns[I]);
      if AlterClause <> '' then
        PushStmt(Format('ALTER TABLE %s %s;', [TableRef, AlterClause]));
    end;
  end;

  // 3. Penghapusan kolom (aman dengan IF EXISTS khas MariaDB)
  for I := 0 to High(AOldDef.Columns) do
  begin
    NewIdx := FindColumnIndex(ANewDef.Columns, AOldDef.Columns[I].Name);
    if NewIdx < 0 then
      PushStmt(Format('ALTER TABLE %s DROP COLUMN IF EXISTS %s;', [
        TableRef, QuoteIdent(AOldDef.Columns[I].Name)
      ]));
  end;
end;

end.

