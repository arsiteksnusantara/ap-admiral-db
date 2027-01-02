unit uDialectMysql;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, uDbTypes, uDbInterfaces, uDialectBase;

type
  // =========================================================================
  // DIALEK MYSQL / MARIADB (PURE FPC, ZERO LCL)
  // Mendukung backtick quoting, inspeksi information_schema, DDL InnoDB
  // lengkap (kolom, PK, indeks, FK), dan skrip ALTER TABLE untuk Designer
  // =========================================================================
  TMysqlDialect = class(TBaseDialect)
  private
    FEngine: TDbEngineType;
    function ResolveSchema(const AConn: IDbConnection;
      const ASchema: string): string; inline;
    function JoinQuotedIdents(const AIdents: TStringArray): string;
    function BuildFkClause(const AFk: TForeignKeyMeta): string;
    class function ExtractPkColumns(const ACols: TColumnMetaArray): TStringArray;
    class function StringArraysEqual(const A, B: TStringArray): Boolean;
    class function ColumnsMetaEqual(const A, B: TColumnMeta): Boolean; inline;
    class function IndexesMetaEqual(const A, B: TIndexMeta): Boolean;
    class function ForeignKeyEqual(const A, B: TForeignKeyMeta): Boolean;
    class function FindColumnByName(const ACols: TColumnMetaArray;
      const AName: string): Integer;
    class function FindIndexByName(const AIndexes: TIndexMetaArray;
      const AName: string): Integer;
    class function FindForeignKeyByName(const AFks: TForeignKeyMetaArray;
      const AName: string): Integer;
  protected
    function BuildColumnDefinition(const ACol: TColumnMeta): string; override;
    function BuildAlterColumnClause(const AOldCol,
      ANewCol: TColumnMeta): string; override;
  public
    constructor Create(AEngine: TDbEngineType = deMariaDB);

    function GetEngineType: TDbEngineType; override;
    function QuoteIdent(const AIdent: string): string; override;
    function EscapeLiteral(const AValue: string): string; override;

    function ListDatabases(const AConn: IDbConnection): TStringArray; override;
    function ListSchemas(const AConn: IDbConnection): TStringArray; override;
    function ListTables(const AConn: IDbConnection;
      const ASchema: string): TTableMetaArray; override;
    function ListViews(const AConn: IDbConnection;
      const ASchema: string): TStringArray; override;
    function ListFunctions(const AConn: IDbConnection;
      const ASchema: string): TStringArray; override;
    function GetTableInfo(const AConn: IDbConnection;
      const ASchema, ATable: string): TTableMeta; override;
    function DescribeTable(const AConn: IDbConnection;
      const ASchema, ATable: string): TTableDef; override;

    function GenerateCreateTableDDL(const ATableDef: TTableDef): string; override;

    // Utilitas DDL tambahan untuk Visual Table Designer (MySQL / MariaDB)
    function BuildCreateIndexDDL(const ASchema, ATable: string;
      const AIdx: TIndexMeta): string;
    function BuildDropIndexDDL(const ASchema, ATable,
      AIndexName: string): string;
    function BuildAddForeignKeyDDL(const ASchema, ATable: string;
      const AFk: TForeignKeyMeta): string;
    function BuildDropForeignKeyDDL(const ASchema, ATable,
      AFkName: string): string;
    function BuildDropTableDDL(const ASchema, ATable: string;
      AIfExists: Boolean = True): string;
    function BuildAlterTableScript(const AOldDef, ANewDef: TTableDef): string;
  end;

implementation

{ TMysqlDialect }

constructor TMysqlDialect.Create(AEngine: TDbEngineType);
begin
  inherited Create;
  if AEngine in [deMySQL, deMariaDB] then
    FEngine := AEngine
  else
    FEngine := deMariaDB;
end;

function TMysqlDialect.GetEngineType: TDbEngineType;
begin
  Result := FEngine;
end;

function TMysqlDialect.ResolveSchema(const AConn: IDbConnection;
  const ASchema: string): string; inline;
begin
  Result := Trim(ASchema);
  if (Result = '') and (AConn <> nil) then
    Result := Trim(AConn.GetCurrentDatabase);
end;

function TMysqlDialect.QuoteIdent(const AIdent: string): string;
begin
  Result := '`' + StringReplace(AIdent, '`', '``', [rfReplaceAll]) + '`';
end;

function TMysqlDialect.JoinQuotedIdents(const AIdents: TStringArray): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(AIdents) do
  begin
    if I > 0 then
      Result := Result + ', ';
    Result := Result + QuoteIdent(Trim(AIdents[I]));
  end;
end;

function TMysqlDialect.BuildFkClause(const AFk: TForeignKeyMeta): string;
var
  RefTarget, ActStr: string;
begin
  Result := '';
  if (Length(AFk.Columns) = 0) or (Trim(AFk.RefTable) = '') then
    Exit;

  if Trim(AFk.Name) <> '' then
    Result := 'CONSTRAINT ' + QuoteIdent(Trim(AFk.Name)) + ' ';

  if Trim(AFk.RefSchema) <> '' then
    RefTarget := QuoteQualifiedName(Trim(AFk.RefSchema), Trim(AFk.RefTable))
  else
    RefTarget := QuoteIdent(Trim(AFk.RefTable));

  Result := Result + 'FOREIGN KEY (' + JoinQuotedIdents(AFk.Columns) +
    ') REFERENCES ' + RefTarget;

  if Length(AFk.RefColumns) > 0 then
    Result := Result + ' (' + JoinQuotedIdents(AFk.RefColumns) + ')';

  ActStr := UpperCase(Trim(AFk.OnUpdate));
  if (ActStr <> '') and (ActStr <> 'RESTRICT') and (ActStr <> 'NO ACTION') then
    Result := Result + ' ON UPDATE ' + ActStr;

  ActStr := UpperCase(Trim(AFk.OnDelete));
  if (ActStr <> '') and (ActStr <> 'RESTRICT') and (ActStr <> 'NO ACTION') then
    Result := Result + ' ON DELETE ' + ActStr;
end;

class function TMysqlDialect.ExtractPkColumns(
  const ACols: TColumnMetaArray): TStringArray;
var
  I, Cnt: Integer;
begin
  Result := nil;
  Cnt := 0;
  for I := 0 to High(ACols) do
  begin
    if ACols[I].IsPrimaryKey then
    begin
      SetLength(Result, Cnt + 1);
      Result[Cnt] := Trim(ACols[I].Name);
      Inc(Cnt);
    end;
  end;
end;

class function TMysqlDialect.StringArraysEqual(const A, B: TStringArray): Boolean;
var
  I: Integer;
begin
  if Length(A) <> Length(B) then
    Exit(False);
  for I := 0 to High(A) do
    if not SameText(Trim(A[I]), Trim(B[I])) then
      Exit(False);
  Result := True;
end;

class function TMysqlDialect.ColumnsMetaEqual(const A, B: TColumnMeta): Boolean; inline;
begin
  Result :=
    SameText(Trim(A.Name), Trim(B.Name)) and
    SameText(Trim(A.RawTypeName), Trim(B.RawTypeName)) and
    (A.IsNullable = B.IsNullable) and
    (Trim(A.DefaultValue) = Trim(B.DefaultValue)) and
    (A.IsAutoIncrement = B.IsAutoIncrement) and
    (Trim(A.Comment) = Trim(B.Comment));
end;

class function TMysqlDialect.IndexesMetaEqual(const A, B: TIndexMeta): Boolean;
begin
  Result :=
    SameText(Trim(A.Name), Trim(B.Name)) and
    (A.IsUnique = B.IsUnique) and
    (A.IsPrimary = B.IsPrimary) and
    SameText(Trim(A.IndexType), Trim(B.IndexType)) and
    StringArraysEqual(A.Columns, B.Columns);
end;

class function TMysqlDialect.ForeignKeyEqual(const A, B: TForeignKeyMeta): Boolean;
begin
  Result :=
    SameText(Trim(A.Name), Trim(B.Name)) and
    SameText(Trim(A.RefSchema), Trim(B.RefSchema)) and
    SameText(Trim(A.RefTable), Trim(B.RefTable)) and
    SameText(Trim(A.OnUpdate), Trim(B.OnUpdate)) and
    SameText(Trim(A.OnDelete), Trim(B.OnDelete)) and
    StringArraysEqual(A.Columns, B.Columns) and
    StringArraysEqual(A.RefColumns, B.RefColumns);
end;

class function TMysqlDialect.FindColumnByName(const ACols: TColumnMetaArray;
  const AName: string): Integer;
var
  I: Integer;
begin
  for I := 0 to High(ACols) do
    if SameText(Trim(ACols[I].Name), Trim(AName)) then
      Exit(I);
  Result := -1;
end;

class function TMysqlDialect.FindIndexByName(const AIndexes: TIndexMetaArray;
  const AName: string): Integer;
var
  I: Integer;
begin
  for I := 0 to High(AIndexes) do
    if SameText(Trim(AIndexes[I].Name), Trim(AName)) then
      Exit(I);
  Result := -1;
end;

class function TMysqlDialect.FindForeignKeyByName(
  const AFks: TForeignKeyMetaArray; const AName: string): Integer;
var
  I: Integer;
begin
  for I := 0 to High(AFks) do
    if SameText(Trim(AFks[I].Name), Trim(AName)) then
      Exit(I);
  Result := -1;
end;

function TMysqlDialect.EscapeLiteral(const AValue: string): string;
var
  I, Len, OutPos: SizeInt;
  Buf: string;
  Ch: AnsiChar;
begin
  Len := Length(AValue);
  if Len = 0 then
    Exit('''''');

  // Alokasi maksimal (2x + 2 kutip) dalam satu pass tanpa realokasi berulang
  SetLength(Buf, (Len * 2) + 2);
  Buf[1] := '''';
  OutPos := 2;

  for I := 1 to Len do
  begin
    Ch := AValue[I];
    case Ch of
      '''', '\':
        begin
          Buf[OutPos] := '\';
          Inc(OutPos);
          Buf[OutPos] := Ch;
          Inc(OutPos);
        end;
      #0:
        begin
          Buf[OutPos] := '\';
          Inc(OutPos);
          Buf[OutPos] := '0';
          Inc(OutPos);
        end;
      #10:
        begin
          Buf[OutPos] := '\';
          Inc(OutPos);
          Buf[OutPos] := 'n';
          Inc(OutPos);
        end;
      #13:
        begin
          Buf[OutPos] := '\';
          Inc(OutPos);
          Buf[OutPos] := 'r';
          Inc(OutPos);
        end;
      #26:
        begin
          Buf[OutPos] := '\';
          Inc(OutPos);
          Buf[OutPos] := 'Z';
          Inc(OutPos);
        end;
    else
      Buf[OutPos] := Ch;
      Inc(OutPos);
    end;
  end;

  Buf[OutPos] := '''';
  SetLength(Buf, OutPos);
  Result := Buf;
end;

function TMysqlDialect.BuildColumnDefinition(const ACol: TColumnMeta): string;
var
  TypeStr, DefVal: string;
begin
  TypeStr := Trim(ACol.RawTypeName);
  if TypeStr = '' then
    TypeStr := 'VARCHAR(255)';

  Result := QuoteIdent(Trim(ACol.Name)) + ' ' + TypeStr;
  if not ACol.IsNullable then
    Result := Result + ' NOT NULL'
  else
    Result := Result + ' NULL';

  DefVal := Trim(ACol.DefaultValue);
  if DefVal <> '' then
    Result := Result + ' DEFAULT ' + DefVal;

  if ACol.IsAutoIncrement then
    Result := Result + ' AUTO_INCREMENT';

  if Trim(ACol.Comment) <> '' then
    Result := Result + ' COMMENT ' + EscapeLiteral(ACol.Comment);
end;

function TMysqlDialect.BuildAlterColumnClause(const AOldCol,
  ANewCol: TColumnMeta): string;
begin
  if not SameText(Trim(AOldCol.Name), Trim(ANewCol.Name)) then
    Result := 'CHANGE COLUMN ' + QuoteIdent(Trim(AOldCol.Name)) + ' ' + BuildColumnDefinition(ANewCol)
  else
    Result := 'MODIFY COLUMN ' + BuildColumnDefinition(ANewCol);
end;

function TMysqlDialect.ListDatabases(const AConn: IDbConnection): TStringArray;
begin
  Result := ExecSingleColumnList(
    AConn,
    'SELECT SCHEMA_NAME FROM information_schema.SCHEMATA ORDER BY SCHEMA_NAME ASC;'
  );
end;

function TMysqlDialect.ListSchemas(const AConn: IDbConnection): TStringArray;
begin
  Result := ListDatabases(AConn);
end;

function TMysqlDialect.ListTables(const AConn: IDbConnection;
  const ASchema: string): TTableMetaArray;
var
  EffSchema, Sql: string;
  RS: IDbResultSet;
  Affected, I, N: Int64;
  Elapsed: Double;
begin
  Result := nil;
  if (AConn = nil) or (not AConn.IsConnected) then
    Exit;

  EffSchema := ResolveSchema(AConn, ASchema);
  if EffSchema = '' then
    Exit;

  Sql := Format(
    'SELECT TABLE_NAME, COALESCE(ENGINE, ''''), COALESCE(TABLE_ROWS, 0),' +
    ' COALESCE(DATA_LENGTH, 0), COALESCE(INDEX_LENGTH, 0), COALESCE(TABLE_COMMENT, '''') ' +
    'FROM information_schema.TABLES ' +
    'WHERE TABLE_SCHEMA = %s AND TABLE_TYPE = ''BASE TABLE'' ' +
    'ORDER BY TABLE_NAME ASC;',
    [EscapeLiteral(EffSchema)]
  );

  RS := AConn.ExecuteQuery(Sql, Affected, Elapsed);
  if (RS = nil) or (RS.RowCount <= 0) then
    Exit;

  N := RS.RowCount;
  SetLength(Result, N);
  for I := 0 to N - 1 do
  begin
    Result[I] := Default(TTableMeta);
    Result[I].Schema         := EffSchema;
    Result[I].Name           := RS.GetString(I, 0);
    Result[I].Engine         := RS.GetString(I, 1);
    Result[I].EstRows        := StrToInt64Def(RS.GetString(I, 2), -1);
    Result[I].TableSizeBytes := StrToInt64Def(RS.GetString(I, 3), -1);
    Result[I].IndexSizeBytes := StrToInt64Def(RS.GetString(I, 4), -1);
    Result[I].Comment        := RS.GetString(I, 5);
    Result[I].Tablespace     := EffSchema;
    Result[I].IsView         := False;
  end;
end;

function TMysqlDialect.ListViews(const AConn: IDbConnection;
  const ASchema: string): TStringArray;
var
  EffSchema, Sql: string;
begin
  EffSchema := ResolveSchema(AConn, ASchema);
  if EffSchema = '' then
    Exit(nil);

  Sql := Format(
    'SELECT TABLE_NAME FROM information_schema.VIEWS ' +
    'WHERE TABLE_SCHEMA = %s ORDER BY TABLE_NAME ASC;',
    [EscapeLiteral(EffSchema)]
  );
  Result := ExecSingleColumnList(AConn, Sql);
end;

function TMysqlDialect.ListFunctions(const AConn: IDbConnection;
  const ASchema: string): TStringArray;
var
  EffSchema, Sql: string;
begin
  EffSchema := ResolveSchema(AConn, ASchema);
  if EffSchema = '' then
    Exit(nil);

  Sql := Format(
    'SELECT ROUTINE_NAME FROM information_schema.ROUTINES ' +
    'WHERE ROUTINE_SCHEMA = %s ORDER BY ROUTINE_TYPE, ROUTINE_NAME ASC;',
    [EscapeLiteral(EffSchema)]
  );
  Result := ExecSingleColumnList(AConn, Sql);
end;

function TMysqlDialect.GetTableInfo(const AConn: IDbConnection;
  const ASchema, ATable: string): TTableMeta;
var
  EffSchema, Sql, PkList: string;
  RS: IDbResultSet;
  Affected, I: Int64;
  Elapsed: Double;
begin
  Result := Default(TTableMeta);
  EffSchema := ResolveSchema(AConn, ASchema);
  Result.Schema         := EffSchema;
  Result.Name           := ATable;
  Result.Tablespace     := EffSchema;
  Result.EstRows        := -1;
  Result.TableSizeBytes := -1;
  Result.IndexSizeBytes := -1;

  if (AConn = nil) or (not AConn.IsConnected) or (EffSchema = '') or (Trim(ATable) = '') then
    Exit;

  Sql := Format(
    'SELECT TABLE_TYPE, COALESCE(ENGINE, ''''), COALESCE(TABLE_ROWS, -1),' +
    ' COALESCE(DATA_LENGTH, -1), COALESCE(INDEX_LENGTH, -1), COALESCE(TABLE_COMMENT, '''') ' +
    'FROM information_schema.TABLES ' +
    'WHERE TABLE_SCHEMA = %s AND TABLE_NAME = %s LIMIT 1;',
    [EscapeLiteral(EffSchema), EscapeLiteral(ATable)]
  );
  RS := AConn.ExecuteQuery(Sql, Affected, Elapsed);
  if (RS <> nil) and (RS.RowCount > 0) then
  begin
    Result.IsView         := SameText(RS.GetString(0, 0), 'VIEW');
    Result.Engine         := RS.GetString(0, 1);
    Result.EstRows        := StrToInt64Def(RS.GetString(0, 2), -1);
    Result.TableSizeBytes := StrToInt64Def(RS.GetString(0, 3), -1);
    Result.IndexSizeBytes := StrToInt64Def(RS.GetString(0, 4), -1);
    Result.Comment        := RS.GetString(0, 5);
  end;

  if not Result.IsView then
  begin
    Sql := Format(
      'SELECT COLUMN_NAME FROM information_schema.KEY_COLUMN_USAGE ' +
      'WHERE TABLE_SCHEMA = %s AND TABLE_NAME = %s AND CONSTRAINT_NAME = ''PRIMARY'' ' +
      'ORDER BY ORDINAL_POSITION ASC;',
      [EscapeLiteral(EffSchema), EscapeLiteral(ATable)]
    );
    RS := AConn.ExecuteQuery(Sql, Affected, Elapsed);
    if RS <> nil then
    begin
      PkList := '';
      for I := 0 to RS.RowCount - 1 do
      begin
        if PkList <> '' then
          PkList := PkList + ', ';
        PkList := PkList + RS.GetString(I, 0);
      end;
      Result.PrimaryKey := PkList;
    end;
  end;
end;

function TMysqlDialect.DescribeTable(const AConn: IDbConnection;
  const ASchema, ATable: string): TTableDef;
var
  EffSchema, Sql, CurName, LastName: string;
  RS: IDbResultSet;
  Affected, I, N: Int64;
  Elapsed: Double;
  IdxCount, IdxColCount, FkCount, FkColCount: Integer;
begin
  Result := Default(TTableDef);
  EffSchema := ResolveSchema(AConn, ASchema);
  if (AConn = nil) or (not AConn.IsConnected) or (EffSchema = '') or (Trim(ATable) = '') then
    Exit;

  // 1. Metadata dasar tabel
  Result.Meta := GetTableInfo(AConn, EffSchema, ATable);

  // 2. Definisi kolom dari information_schema.COLUMNS
  Sql := Format(
    'SELECT COLUMN_NAME, COLUMN_TYPE, COALESCE(CHARACTER_MAXIMUM_LENGTH, 0),' +
    ' COALESCE(NUMERIC_PRECISION, 0), COALESCE(NUMERIC_SCALE, 0),' +
    ' IS_NULLABLE, COLUMN_KEY, EXTRA, COLUMN_DEFAULT, COALESCE(COLUMN_COMMENT, '''') ' +
    'FROM information_schema.COLUMNS ' +
    'WHERE TABLE_SCHEMA = %s AND TABLE_NAME = %s ' +
    'ORDER BY ORDINAL_POSITION ASC;',
    [EscapeLiteral(EffSchema), EscapeLiteral(ATable)]
  );
  RS := AConn.ExecuteQuery(Sql, Affected, Elapsed);
  if (RS <> nil) and (RS.RowCount > 0) then
  begin
    N := RS.RowCount;
    SetLength(Result.Columns, N);
    for I := 0 to N - 1 do
    begin
      Result.Columns[I] := Default(TColumnMeta);
      Result.Columns[I].Name            := RS.GetString(I, 0);
      Result.Columns[I].RawTypeName     := RS.GetString(I, 1);
      Result.Columns[I].FieldType       := NormalizeFieldType(Result.Columns[I].RawTypeName);
      Result.Columns[I].Length          := StrToIntDef(RS.GetString(I, 2), 0);
      Result.Columns[I].Precision       := StrToIntDef(RS.GetString(I, 3), 0);
      Result.Columns[I].Scale           := StrToIntDef(RS.GetString(I, 4), 0);
      Result.Columns[I].IsNullable      := SameText(RS.GetString(I, 5), 'YES');
      Result.Columns[I].IsPrimaryKey    := SameText(RS.GetString(I, 6), 'PRI');
      Result.Columns[I].IsAutoIncrement := Pos('auto_increment', LowerCase(RS.GetString(I, 7))) > 0;
      if not RS.IsNull(I, 8) then
        Result.Columns[I].DefaultValue  := RS.GetString(I, 8);
      Result.Columns[I].Comment         := RS.GetString(I, 9);
    end;
  end;

  if Result.Meta.IsView then
    Exit;

  // 3. Indeks dari information_schema.STATISTICS
  Sql := Format(
    'SELECT INDEX_NAME, NON_UNIQUE, COALESCE(INDEX_TYPE, ''BTREE''), COLUMN_NAME ' +
    'FROM information_schema.STATISTICS ' +
    'WHERE TABLE_SCHEMA = %s AND TABLE_NAME = %s ' +
    'ORDER BY INDEX_NAME ASC, SEQ_IN_INDEX ASC;',
    [EscapeLiteral(EffSchema), EscapeLiteral(ATable)]
  );
  RS := AConn.ExecuteQuery(Sql, Affected, Elapsed);
  if (RS <> nil) and (RS.RowCount > 0) then
  begin
    IdxCount := 0;
    LastName := '';
    for I := 0 to RS.RowCount - 1 do
    begin
      CurName := RS.GetString(I, 0);
      if (IdxCount = 0) or (not SameText(CurName, LastName)) then
      begin
        SetLength(Result.Indexes, IdxCount + 1);
        Result.Indexes[IdxCount] := Default(TIndexMeta);
        Result.Indexes[IdxCount].Name      := CurName;
        Result.Indexes[IdxCount].IsUnique  := StrToIntDef(RS.GetString(I, 1), 1) = 0;
        Result.Indexes[IdxCount].IsPrimary := SameText(CurName, 'PRIMARY');
        Result.Indexes[IdxCount].IndexType := RS.GetString(I, 2);
        LastName := CurName;
        Inc(IdxCount);
      end;

      IdxColCount := Length(Result.Indexes[IdxCount - 1].Columns);
      SetLength(Result.Indexes[IdxCount - 1].Columns, IdxColCount + 1);
      Result.Indexes[IdxCount - 1].Columns[IdxColCount] := RS.GetString(I, 3);
    end;
  end;

  // 4. Foreign Keys dari KEY_COLUMN_USAGE + REFERENTIAL_CONSTRAINTS
  Sql := Format(
    'SELECT kcu.CONSTRAINT_NAME, kcu.COLUMN_NAME, kcu.REFERENCED_TABLE_SCHEMA,' +
    ' kcu.REFERENCED_TABLE_NAME, kcu.REFERENCED_COLUMN_NAME,' +
    ' COALESCE(rc.UPDATE_RULE, ''RESTRICT''), COALESCE(rc.DELETE_RULE, ''RESTRICT'') ' +
    'FROM information_schema.KEY_COLUMN_USAGE kcu ' +
    'JOIN information_schema.REFERENTIAL_CONSTRAINTS rc ' +
    '  ON rc.CONSTRAINT_SCHEMA = kcu.TABLE_SCHEMA ' +
    ' AND rc.CONSTRAINT_NAME = kcu.CONSTRAINT_NAME ' +
    ' AND rc.TABLE_NAME = kcu.TABLE_NAME ' +
    'WHERE kcu.TABLE_SCHEMA = %s AND kcu.TABLE_NAME = %s ' +
    '  AND kcu.REFERENCED_TABLE_NAME IS NOT NULL ' +
    'ORDER BY kcu.CONSTRAINT_NAME ASC, kcu.ORDINAL_POSITION ASC;',
    [EscapeLiteral(EffSchema), EscapeLiteral(ATable)]
  );
  RS := AConn.ExecuteQuery(Sql, Affected, Elapsed);
  if (RS <> nil) and (RS.RowCount > 0) then
  begin
    FkCount := 0;
    LastName := '';
    for I := 0 to RS.RowCount - 1 do
    begin
      CurName := RS.GetString(I, 0);
      if (FkCount = 0) or (not SameText(CurName, LastName)) then
      begin
        SetLength(Result.ForeignKeys, FkCount + 1);
        Result.ForeignKeys[FkCount] := Default(TForeignKeyMeta);
        Result.ForeignKeys[FkCount].Name      := CurName;
        Result.ForeignKeys[FkCount].RefSchema := RS.GetString(I, 2);
        Result.ForeignKeys[FkCount].RefTable  := RS.GetString(I, 3);
        Result.ForeignKeys[FkCount].OnUpdate  := RS.GetString(I, 5);
        Result.ForeignKeys[FkCount].OnDelete  := RS.GetString(I, 6);
        LastName := CurName;
        Inc(FkCount);
      end;

      FkColCount := Length(Result.ForeignKeys[FkCount - 1].Columns);
      SetLength(Result.ForeignKeys[FkCount - 1].Columns, FkColCount + 1);
      Result.ForeignKeys[FkCount - 1].Columns[FkColCount] := RS.GetString(I, 1);

      SetLength(Result.ForeignKeys[FkCount - 1].RefColumns, FkColCount + 1);
      Result.ForeignKeys[FkCount - 1].RefColumns[FkColCount] := RS.GetString(I, 4);
    end;
  end;
end;

function TMysqlDialect.GenerateCreateTableDDL(const ATableDef: TTableDef): string;
var
  SB: TStringBuilder;
  I: Integer;
  FirstItem: Boolean;
  PkCols: TStringArray;
  TblRef, Eng, FkClause, IdxType: string;
begin
  TblRef := QuoteQualifiedName(ATableDef.Meta.Schema, ATableDef.Meta.Name);
  PkCols := ExtractPkColumns(ATableDef.Columns);

  SB := TStringBuilder.Create(640);
  try
    SB.Append('CREATE TABLE ').Append(TblRef).Append(' (').Append(LineEnding);
    FirstItem := True;

    for I := 0 to High(ATableDef.Columns) do
    begin
      if not FirstItem then
        SB.Append(',').Append(LineEnding);
      FirstItem := False;
      SB.Append('  ').Append(BuildColumnDefinition(ATableDef.Columns[I]));
    end;

    if Length(PkCols) > 0 then
    begin
      if not FirstItem then
        SB.Append(',').Append(LineEnding);
      FirstItem := False;
      SB.Append('  PRIMARY KEY (').Append(JoinQuotedIdents(PkCols)).Append(')');
    end;

    for I := 0 to High(ATableDef.Indexes) do
    begin
      if ATableDef.Indexes[I].IsPrimary or
         SameText(Trim(ATableDef.Indexes[I].Name), 'PRIMARY') or
         (Trim(ATableDef.Indexes[I].Name) = '') or
         (Length(ATableDef.Indexes[I].Columns) = 0) then
        Continue;

      if not FirstItem then
        SB.Append(',').Append(LineEnding);
      FirstItem := False;

      if ATableDef.Indexes[I].IsUnique then
        SB.Append('  UNIQUE KEY ')
      else
        SB.Append('  KEY ');

      SB.Append(QuoteIdent(Trim(ATableDef.Indexes[I].Name)))
        .Append(' (').Append(JoinQuotedIdents(ATableDef.Indexes[I].Columns)).Append(')');

      IdxType := UpperCase(Trim(ATableDef.Indexes[I].IndexType));
      if (IdxType <> '') and (IdxType <> 'BTREE') then
        SB.Append(' USING ').Append(IdxType);
    end;

    for I := 0 to High(ATableDef.ForeignKeys) do
    begin
      FkClause := BuildFkClause(ATableDef.ForeignKeys[I]);
      if FkClause = '' then
        Continue;

      if not FirstItem then
        SB.Append(',').Append(LineEnding);
      FirstItem := False;
      SB.Append('  ').Append(FkClause);
    end;

    Eng := Trim(ATableDef.Meta.Engine);
    if Eng = '' then
      Eng := 'InnoDB';

    SB.Append(LineEnding).Append(') ENGINE=').Append(Eng)
      .Append(' DEFAULT CHARSET=utf8mb4');

    if Trim(ATableDef.Meta.Comment) <> '' then
      SB.Append(' COMMENT=').Append(EscapeLiteral(ATableDef.Meta.Comment));

    SB.Append(';');
    Result := SB.ToString;
  finally
    SB.Free;
  end;
end;

function TMysqlDialect.BuildCreateIndexDDL(const ASchema, ATable: string;
  const AIdx: TIndexMeta): string;
var
  TblRef, IdxType: string;
begin
  Result := '';
  if AIdx.IsPrimary or SameText(Trim(AIdx.Name), 'PRIMARY') or
     (Trim(AIdx.Name) = '') or (Length(AIdx.Columns) = 0) then
    Exit;

  TblRef := QuoteQualifiedName(ASchema, ATable);
  if AIdx.IsUnique then
    Result := 'ALTER TABLE ' + TblRef + ' ADD UNIQUE INDEX '
  else
    Result := 'ALTER TABLE ' + TblRef + ' ADD INDEX ';

  Result := Result + QuoteIdent(Trim(AIdx.Name)) +
    ' (' + JoinQuotedIdents(AIdx.Columns) + ')';

  IdxType := UpperCase(Trim(AIdx.IndexType));
  if (IdxType <> '') and (IdxType <> 'BTREE') then
    Result := Result + ' USING ' + IdxType;

  Result := Result + ';';
end;

function TMysqlDialect.BuildDropIndexDDL(const ASchema, ATable,
  AIndexName: string): string;
begin
  if (Trim(ATable) = '') or (Trim(AIndexName) = '') then
    Exit('');
  Result := 'ALTER TABLE ' + QuoteQualifiedName(ASchema, ATable) +
    ' DROP INDEX ' + QuoteIdent(Trim(AIndexName)) + ';';
end;

function TMysqlDialect.BuildAddForeignKeyDDL(const ASchema, ATable: string;
  const AFk: TForeignKeyMeta): string;
var
  FkClause: string;
begin
  FkClause := BuildFkClause(AFk);
  if (Trim(ATable) = '') or (FkClause = '') then
    Exit('');
  Result := 'ALTER TABLE ' + QuoteQualifiedName(ASchema, ATable) +
    ' ADD ' + FkClause + ';';
end;

function TMysqlDialect.BuildDropForeignKeyDDL(const ASchema, ATable,
  AFkName: string): string;
begin
  if (Trim(ATable) = '') or (Trim(AFkName) = '') then
    Exit('');
  Result := 'ALTER TABLE ' + QuoteQualifiedName(ASchema, ATable) +
    ' DROP FOREIGN KEY ' + QuoteIdent(Trim(AFkName)) + ';';
end;

function TMysqlDialect.BuildDropTableDDL(const ASchema, ATable: string;
  AIfExists: Boolean): string;
begin
  if Trim(ATable) = '' then
    Exit('');
  if AIfExists then
    Result := 'DROP TABLE IF EXISTS ' + QuoteQualifiedName(ASchema, Trim(ATable)) + ';'
  else
    Result := 'DROP TABLE ' + QuoteQualifiedName(ASchema, Trim(ATable)) + ';';
end;

function TMysqlDialect.BuildAlterTableScript(const AOldDef,
  ANewDef: TTableDef): string;
var
  EffSchema, CurTable, TblRef, OptClause, Stmt: string;
  OldPk, NewPk: TStringArray;
  PkChanged: Boolean;
  I, MatchIdx: Integer;
  SB: TStringBuilder;
begin
  EffSchema := Trim(ANewDef.Meta.Schema);
  if EffSchema = '' then
    EffSchema := Trim(AOldDef.Meta.Schema);

  CurTable := Trim(AOldDef.Meta.Name);
  OldPk := ExtractPkColumns(AOldDef.Columns);
  NewPk := ExtractPkColumns(ANewDef.Columns);
  PkChanged := not StringArraysEqual(OldPk, NewPk);

  SB := TStringBuilder.Create(512);
  try
    // 1. Rename tabel bila nama berubah
    if not SameText(CurTable, Trim(ANewDef.Meta.Name)) then
    begin
      SB.Append('RENAME TABLE ')
        .Append(QuoteQualifiedName(EffSchema, CurTable))
        .Append(' TO ')
        .Append(QuoteQualifiedName(EffSchema, Trim(ANewDef.Meta.Name)))
        .Append(';').Append(LineEnding);
      CurTable := Trim(ANewDef.Meta.Name);
    end;

    TblRef := QuoteQualifiedName(EffSchema, CurTable);

    // 2. Hapus Foreign Key yang dibuang atau berubah
    for I := 0 to High(AOldDef.ForeignKeys) do
    begin
      MatchIdx := FindForeignKeyByName(ANewDef.ForeignKeys, AOldDef.ForeignKeys[I].Name);
      if (MatchIdx < 0) or (not ForeignKeyEqual(AOldDef.ForeignKeys[I], ANewDef.ForeignKeys[MatchIdx])) then
      begin
        Stmt := BuildDropForeignKeyDDL(EffSchema, CurTable, AOldDef.ForeignKeys[I].Name);
        if Stmt <> '' then
          SB.Append(Stmt).Append(LineEnding);
      end;
    end;

    // 3. Hapus Indeks non-PK yang dibuang atau berubah
    for I := 0 to High(AOldDef.Indexes) do
    begin
      if AOldDef.Indexes[I].IsPrimary or SameText(Trim(AOldDef.Indexes[I].Name), 'PRIMARY') then
        Continue;
      MatchIdx := FindIndexByName(ANewDef.Indexes, AOldDef.Indexes[I].Name);
      if (MatchIdx < 0) or (not IndexesMetaEqual(AOldDef.Indexes[I], ANewDef.Indexes[MatchIdx])) then
      begin
        Stmt := BuildDropIndexDDL(EffSchema, CurTable, AOldDef.Indexes[I].Name);
        if Stmt <> '' then
          SB.Append(Stmt).Append(LineEnding);
      end;
    end;

    // 4. Hapus Primary Key lama bila susunan PK berubah
    if PkChanged and (Length(OldPk) > 0) then
      SB.Append('ALTER TABLE ').Append(TblRef).Append(' DROP PRIMARY KEY;').Append(LineEnding);

    // 5. Hapus kolom yang dibuang
    for I := 0 to High(AOldDef.Columns) do
    begin
      if FindColumnByName(ANewDef.Columns, AOldDef.Columns[I].Name) < 0 then
        SB.Append('ALTER TABLE ').Append(TblRef)
          .Append(' DROP COLUMN ').Append(QuoteIdent(Trim(AOldDef.Columns[I].Name)))
          .Append(';').Append(LineEnding);
    end;

    // 6. Tambah kolom baru atau ubah kolom yang berubah
    for I := 0 to High(ANewDef.Columns) do
    begin
      MatchIdx := FindColumnByName(AOldDef.Columns, ANewDef.Columns[I].Name);
      if MatchIdx < 0 then
      begin
        SB.Append('ALTER TABLE ').Append(TblRef)
          .Append(' ADD COLUMN ').Append(BuildColumnDefinition(ANewDef.Columns[I]))
          .Append(';').Append(LineEnding);
      end
      else if not ColumnsMetaEqual(AOldDef.Columns[MatchIdx], ANewDef.Columns[I]) then
      begin
        SB.Append('ALTER TABLE ').Append(TblRef).Append(' ')
          .Append(BuildAlterColumnClause(AOldDef.Columns[MatchIdx], ANewDef.Columns[I]))
          .Append(';').Append(LineEnding);
      end;
    end;

    // 7. Buat Primary Key baru bila susunan PK berubah
    if PkChanged and (Length(NewPk) > 0) then
      SB.Append('ALTER TABLE ').Append(TblRef)
        .Append(' ADD PRIMARY KEY (').Append(JoinQuotedIdents(NewPk))
        .Append(');').Append(LineEnding);

    // 8. Tambah Indeks baru atau yang diperbarui
    for I := 0 to High(ANewDef.Indexes) do
    begin
      if ANewDef.Indexes[I].IsPrimary or SameText(Trim(ANewDef.Indexes[I].Name), 'PRIMARY') then
        Continue;
      MatchIdx := FindIndexByName(AOldDef.Indexes, ANewDef.Indexes[I].Name);
      if (MatchIdx < 0) or (not IndexesMetaEqual(AOldDef.Indexes[MatchIdx], ANewDef.Indexes[I])) then
      begin
        Stmt := BuildCreateIndexDDL(EffSchema, CurTable, ANewDef.Indexes[I]);
        if Stmt <> '' then
          SB.Append(Stmt).Append(LineEnding);
      end;
    end;

    // 9. Tambah Foreign Key baru atau yang diperbarui
    for I := 0 to High(ANewDef.ForeignKeys) do
    begin
      MatchIdx := FindForeignKeyByName(AOldDef.ForeignKeys, ANewDef.ForeignKeys[I].Name);
      if (MatchIdx < 0) or (not ForeignKeyEqual(AOldDef.ForeignKeys[MatchIdx], ANewDef.ForeignKeys[I])) then
      begin
        Stmt := BuildAddForeignKeyDDL(EffSchema, CurTable, ANewDef.ForeignKeys[I]);
        if Stmt <> '' then
          SB.Append(Stmt).Append(LineEnding);
      end;
    end;

    // 10. Perbarui opsi tabel (ENGINE / COMMENT) jika berubah
    OptClause := '';
    if (Trim(ANewDef.Meta.Engine) <> '') and
       (not SameText(Trim(AOldDef.Meta.Engine), Trim(ANewDef.Meta.Engine))) then
      OptClause := OptClause + ' ENGINE=' + Trim(ANewDef.Meta.Engine);

    if Trim(AOldDef.Meta.Comment) <> Trim(ANewDef.Meta.Comment) then
      OptClause := OptClause + ' COMMENT=' + EscapeLiteral(ANewDef.Meta.Comment);

    if OptClause <> '' then
      SB.Append('ALTER TABLE ').Append(TblRef).Append(OptClause).Append(';').Append(LineEnding);

    Result := Trim(SB.ToString);
  finally
    SB.Free;
  end;
end;

end.
