unit uDialectBase;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, uDbTypes, uDbInterfaces;

type
  // =========================================================================
  // KELAS DASAR DIALEK SQL ANSI (PURE FPC, ZERO LCL)
  // Menyediakan utilitas quoting, pemetaan tipe, pembangun query paginasi,
  // dan generator DDL dasar bagi turunan SQLite, MySQL/MariaDB, PostgreSQL
  // =========================================================================
  TBaseDialect = class(TInterfacedObject, IDbDialect)
  protected
    // Utilitas pembentuk identifier & eksekusi metadata
    function QuoteQualifiedName(const ASchema, AName: string): string; virtual;
    function JoinQuotedIdents(const AIdents: TStringArray): string;
    function ExecSingleColumnList(const AConn: IDbConnection;
      const ASql: string): TStringArray;

    // Utilitas perbandingan definisi untuk GenerateAlterTableDDL
    class function FindColumnIndex(const ACols: TColumnMetaArray;
      const AName: string): Integer;
    class function ColumnSignatureEquals(const A, B: TColumnMeta): Boolean;
    function BuildColumnDefinition(const ACol: TColumnMeta): string; virtual;
    function BuildAlterColumnClause(const AOldCol,
      ANewCol: TColumnMeta): string; virtual;
  public
    // Pemetaan nama tipe mentah DBMS ke enumerasi TDbFieldType standar
    class function NormalizeFieldType(const ARawType: string): TDbFieldType;

    // Implementasi IDbDialect
    function GetEngineType: TDbEngineType; virtual; abstract;

    function QuoteIdent(const AIdent: string): string; virtual;
    function EscapeLiteral(const AValue: string): string; virtual;

    function BuildPagedSelect(const ASchema, ATable, AWhere, AOrderBy: string;
      ALimit, AOffset: Int64): string; virtual;
    function BuildCountQuery(const ASchema, ATable,
      AWhere: string): string; virtual;
    function BuildExplainQuery(const ASql: string): string; virtual;

    function ListDatabases(const AConn: IDbConnection): TStringArray; virtual;
    function ListSchemas(const AConn: IDbConnection): TStringArray; virtual;
    function ListTables(const AConn: IDbConnection;
      const ASchema: string): TTableMetaArray; virtual; abstract;
    function ListViews(const AConn: IDbConnection;
      const ASchema: string): TStringArray; virtual;
    function ListFunctions(const AConn: IDbConnection;
      const ASchema: string): TStringArray; virtual;
    function GetTableInfo(const AConn: IDbConnection;
      const ASchema, ATable: string): TTableMeta; virtual;
    function DescribeTable(const AConn: IDbConnection;
      const ASchema, ATable: string): TTableDef; virtual; abstract;

    function GenerateCreateTableDDL(const ATableDef: TTableDef): string; virtual;
    function GenerateAlterTableDDL(const AOldDef,
      ANewDef: TTableDef): TStringArray; virtual;
  end;

implementation

{ TBaseDialect }

function TBaseDialect.QuoteIdent(const AIdent: string): string;
begin
  Result := '"' + StringReplace(AIdent, '"', '""', [rfReplaceAll]) + '"';
end;

function TBaseDialect.EscapeLiteral(const AValue: string): string;
begin
  Result := '''' + StringReplace(AValue, '''', '''''', [rfReplaceAll]) + '''';
end;

function TBaseDialect.QuoteQualifiedName(const ASchema, AName: string): string;
begin
  if Trim(ASchema) <> '' then
    Result := QuoteIdent(Trim(ASchema)) + '.' + QuoteIdent(Trim(AName))
  else
    Result := QuoteIdent(Trim(AName));
end;

function TBaseDialect.JoinQuotedIdents(const AIdents: TStringArray): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(AIdents) do
  begin
    if I > 0 then
      Result := Result + ', ';
    Result := Result + QuoteIdent(AIdents[I]);
  end;
end;

function TBaseDialect.ExecSingleColumnList(const AConn: IDbConnection;
  const ASql: string): TStringArray;
var
  RS: IDbResultSet;
  Affected: Int64;
  Elapsed: Double;
  RowCount, I: Int64;
begin
  Result := nil;
  if (AConn = nil) or (not AConn.IsConnected) or (Trim(ASql) = '') then
    Exit;

  RS := AConn.ExecuteQuery(ASql, Affected, Elapsed);
  if (RS = nil) or (RS.FieldCount <= 0) then
    Exit;

  RowCount := RS.RowCount;
  if RowCount <= 0 then
    Exit;

  SetLength(Result, RowCount);
  for I := 0 to RowCount - 1 do
    Result[I] := RS.GetString(I, 0);
end;

class function TBaseDialect.NormalizeFieldType(const ARawType: string): TDbFieldType;
var
  T: string;
  ParenPos: SizeInt;
begin
  T := UpperCase(Trim(ARawType));
  if T = '' then
    Exit(ftUnknown);

  ParenPos := Pos('(', T);
  if ParenPos > 0 then
    T := Trim(Copy(T, 1, ParenPos - 1));

  if (Pos('BIGINT', T) > 0) or (T = 'INT8') or (T = 'BIGSERIAL') then
    Result := ftBigInt
  else if (Pos('INT', T) > 0) or (T = 'SERIAL') or (T = 'YEAR') then
    Result := ftInteger
  else if (Pos('BOOL', T) > 0) or (T = 'BIT') then
    Result := ftBoolean
  else if (Pos('DECIMAL', T) > 0) or (Pos('NUMERIC', T) > 0) or (Pos('MONEY', T) > 0) then
    Result := ftDecimal
  else if (Pos('FLOAT', T) > 0) or (Pos('DOUBLE', T) > 0) or (Pos('REAL', T) > 0) then
    Result := ftFloat
  else if (Pos('UUID', T) > 0) then
    Result := ftUuid
  else if (Pos('JSON', T) > 0) then
    Result := ftJson
  else if (Pos('BLOB', T) > 0) or (Pos('BYTEA', T) > 0) or (Pos('BINARY', T) > 0) then
    Result := ftBlob
  else if (Pos('TIMESTAMP', T) > 0) or (Pos('DATETIME', T) > 0) then
    Result := ftDateTime
  else if (T = 'DATE') then
    Result := ftDate
  else if (Pos('TIME', T) > 0) then
    Result := ftTime
  else if (Pos('TEXT', T) > 0) or (Pos('CLOB', T) > 0) then
    Result := ftText
  else if (Pos('CHAR', T) > 0) or (Pos('ENUM', T) > 0) or (Pos('SET', T) > 0) or (T = 'NAME') then
    Result := ftString
  else
    Result := ftString;
end;

class function TBaseDialect.FindColumnIndex(const ACols: TColumnMetaArray;
  const AName: string): Integer;
var
  I: Integer;
begin
  for I := 0 to High(ACols) do
    if SameText(ACols[I].Name, AName) then
      Exit(I);
  Result := -1;
end;

class function TBaseDialect.ColumnSignatureEquals(const A,
  B: TColumnMeta): Boolean;
begin
  Result :=
    SameText(Trim(A.RawTypeName), Trim(B.RawTypeName)) and
    (A.IsNullable = B.IsNullable) and
    (A.IsAutoIncrement = B.IsAutoIncrement) and
    (Trim(A.DefaultValue) = Trim(B.DefaultValue));
end;

function TBaseDialect.BuildColumnDefinition(const ACol: TColumnMeta): string;
var
  TypeStr: string;
begin
  TypeStr := Trim(ACol.RawTypeName);
  if TypeStr = '' then
    TypeStr := 'TEXT';

  Result := QuoteIdent(ACol.Name) + ' ' + TypeStr;

  if not ACol.IsNullable then
    Result := Result + ' NOT NULL';

  if Trim(ACol.DefaultValue) <> '' then
    Result := Result + ' DEFAULT ' + Trim(ACol.DefaultValue);
end;

function TBaseDialect.BuildAlterColumnClause(const AOldCol,
  ANewCol: TColumnMeta): string;
begin
  Result := 'ALTER COLUMN ' + BuildColumnDefinition(ANewCol);
end;

function TBaseDialect.BuildPagedSelect(const ASchema, ATable, AWhere,
  AOrderBy: string; ALimit, AOffset: Int64): string;
var
  CleanWhere, CleanOrder: string;
begin
  Result := 'SELECT * FROM ' + QuoteQualifiedName(ASchema, ATable);

  CleanWhere := Trim(AWhere);
  if CleanWhere <> '' then
    Result := Result + ' WHERE ' + CleanWhere;

  CleanOrder := Trim(AOrderBy);
  if CleanOrder <> '' then
    Result := Result + ' ORDER BY ' + CleanOrder;

  if ALimit > 0 then
    Result := Result + ' LIMIT ' + IntToStr(ALimit);

  if AOffset > 0 then
    Result := Result + ' OFFSET ' + IntToStr(AOffset);
end;

function TBaseDialect.BuildCountQuery(const ASchema, ATable,
  AWhere: string): string;
var
  CleanWhere: string;
begin
  Result := 'SELECT COUNT(*) FROM ' + QuoteQualifiedName(ASchema, ATable);
  CleanWhere := Trim(AWhere);
  if CleanWhere <> '' then
    Result := Result + ' WHERE ' + CleanWhere;
end;

function TBaseDialect.BuildExplainQuery(const ASql: string): string;
begin
  Result := 'EXPLAIN ' + Trim(ASql);
end;

function TBaseDialect.ListDatabases(const AConn: IDbConnection): TStringArray;
begin
  Result := nil;
end;

function TBaseDialect.ListSchemas(const AConn: IDbConnection): TStringArray;
begin
  Result := nil;
end;

function TBaseDialect.ListViews(const AConn: IDbConnection;
  const ASchema: string): TStringArray;
begin
  Result := nil;
end;

function TBaseDialect.ListFunctions(const AConn: IDbConnection;
  const ASchema: string): TStringArray;
begin
  Result := nil;
end;

function TBaseDialect.GetTableInfo(const AConn: IDbConnection;
  const ASchema, ATable: string): TTableMeta;
var
  Tables: TTableMetaArray;
  I: Integer;
begin
  Result := Default(TTableMeta);
  Result.Schema := ASchema;
  Result.Name := ATable;

  Tables := ListTables(AConn, ASchema);
  for I := 0 to High(Tables) do
  begin
    if SameText(Tables[I].Name, ATable) then
      Exit(Tables[I]);
  end;
end;

function TBaseDialect.GenerateCreateTableDDL(const ATableDef: TTableDef): string;
var
  I, PkCount: Integer;
  Lines, PkCols: TStringArray;
  LineCount: Integer;
  Fk: TForeignKeyMeta;
  FkLine: string;

  procedure PushLine(const S: string);
  begin
    SetLength(Lines, LineCount + 1);
    Lines[LineCount] := S;
    Inc(LineCount);
  end;

begin
  Lines := nil;
  LineCount := 0;
  PkCols := nil;
  PkCount := 0;

  for I := 0 to High(ATableDef.Columns) do
  begin
    PushLine('  ' + BuildColumnDefinition(ATableDef.Columns[I]));
    if ATableDef.Columns[I].IsPrimaryKey then
    begin
      SetLength(PkCols, PkCount + 1);
      PkCols[PkCount] := ATableDef.Columns[I].Name;
      Inc(PkCount);
    end;
  end;

  if PkCount > 0 then
    PushLine('  PRIMARY KEY (' + JoinQuotedIdents(PkCols) + ')');

  for I := 0 to High(ATableDef.ForeignKeys) do
  begin
    Fk := ATableDef.ForeignKeys[I];
    if (Length(Fk.Columns) = 0) or (Trim(Fk.RefTable) = '') then
      Continue;

    FkLine := '  ';
    if Trim(Fk.Name) <> '' then
      FkLine := FkLine + 'CONSTRAINT ' + QuoteIdent(Fk.Name) + ' ';
    FkLine := FkLine + 'FOREIGN KEY (' + JoinQuotedIdents(Fk.Columns) +
      ') REFERENCES ' + QuoteQualifiedName(Fk.RefSchema, Fk.RefTable);
    if Length(Fk.RefColumns) > 0 then
      FkLine := FkLine + ' (' + JoinQuotedIdents(Fk.RefColumns) + ')';
    if Trim(Fk.OnUpdate) <> '' then
      FkLine := FkLine + ' ON UPDATE ' + Trim(Fk.OnUpdate);
    if Trim(Fk.OnDelete) <> '' then
      FkLine := FkLine + ' ON DELETE ' + Trim(Fk.OnDelete);

    PushLine(FkLine);
  end;

  Result := 'CREATE TABLE ' + QuoteQualifiedName(ATableDef.Meta.Schema, ATableDef.Meta.Name) +
    ' (' + LineEnding;
  for I := 0 to LineCount - 1 do
  begin
    Result := Result + Lines[I];
    if I < LineCount - 1 then
      Result := Result + ',';
    Result := Result + LineEnding;
  end;
  Result := Result + ');';
end;

function TBaseDialect.GenerateAlterTableDDL(const AOldDef,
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

  // 2. Kolom baru atau perubahan definisi kolom
  for I := 0 to High(ANewDef.Columns) do
  begin
    OldIdx := FindColumnIndex(AOldDef.Columns, ANewDef.Columns[I].Name);
    if OldIdx < 0 then
      PushStmt(Format('ALTER TABLE %s ADD COLUMN %s;', [
        TableRef, BuildColumnDefinition(ANewDef.Columns[I])
      ]))
    else if not ColumnSignatureEquals(AOldDef.Columns[OldIdx], ANewDef.Columns[I]) then
    begin
      AlterClause := BuildAlterColumnClause(AOldDef.Columns[OldIdx], ANewDef.Columns[I]);
      if AlterClause <> '' then
        PushStmt(Format('ALTER TABLE %s %s;', [TableRef, AlterClause]));
    end;
  end;

  // 3. Kolom yang dihapus
  for I := 0 to High(AOldDef.Columns) do
  begin
    NewIdx := FindColumnIndex(ANewDef.Columns, AOldDef.Columns[I].Name);
    if NewIdx < 0 then
      PushStmt(Format('ALTER TABLE %s DROP COLUMN %s;', [
        TableRef, QuoteIdent(AOldDef.Columns[I].Name)
      ]));
  end;
end;

end.

