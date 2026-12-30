unit uDialectMysql;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, uDbTypes, uDbInterfaces, uDialectBase;

type
  // =========================================================================
  // DIALEK MYSQL / MARIADB (PURE FPC, ZERO LCL)
  // Mendukung backtick quoting, inspeksi information_schema, dan DDL InnoDB
  // =========================================================================
  TMysqlDialect = class(TBaseDialect)
  private
    FEngine: TDbEngineType;
    function ResolveSchema(const AConn: IDbConnection;
      const ASchema: string): string; inline;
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
begin
  Result := inherited BuildColumnDefinition(ACol);
  if ACol.IsAutoIncrement then
    Result := Result + ' AUTO_INCREMENT';
  if Trim(ACol.Comment) <> '' then
    Result := Result + ' COMMENT ' + EscapeLiteral(ACol.Comment);
end;

function TMysqlDialect.BuildAlterColumnClause(const AOldCol,
  ANewCol: TColumnMeta): string;
begin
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
  Eng, Suffix: string;
begin
  Result := inherited GenerateCreateTableDDL(ATableDef);
  Eng := Trim(ATableDef.Meta.Engine);
  if Eng = '' then
    Eng := 'InnoDB';

  Suffix := ' ENGINE=' + Eng + ' DEFAULT CHARSET=utf8mb4';
  if Trim(ATableDef.Meta.Comment) <> '' then
    Suffix := Suffix + ' COMMENT=' + EscapeLiteral(ATableDef.Meta.Comment);

  // Sisipkan opsi tabel sebelum titik koma penutup
  if (Length(Result) > 0) and (Result[Length(Result)] = ';') then
    Result := Copy(Result, 1, Length(Result) - 1) + Suffix + ';';
end;

end.

