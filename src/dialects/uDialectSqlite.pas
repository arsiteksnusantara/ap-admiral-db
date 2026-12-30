unit uDialectSqlite;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, uDbTypes, uDbInterfaces, uDialectBase;

type
  // =========================================================================
  // DIALEK SQLITE 3 (PURE FPC, ZERO LCL)
  // Mendukung inspeksi PRAGMA/sqlite_master, EXPLAIN QUERY PLAN, dan DDL
  // =========================================================================
  TSqliteDialect = class(TBaseDialect)
  private
    function GetMasterTableRef(const ASchema: string): string; inline;
    function BuildPragmaPrefix(const ASchema: string): string; inline;
    function HasInlineAutoIncPk(const ATableDef: TTableDef;
      out APkColIdx: Integer): Boolean;
  protected
    function BuildColumnDefinition(const ACol: TColumnMeta): string; override;
    function BuildAlterColumnClause(const AOldCol,
      ANewCol: TColumnMeta): string; override;
  public
    function GetEngineType: TDbEngineType; override;
    function BuildExplainQuery(const ASql: string): string; override;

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

{ TSqliteDialect }

function TSqliteDialect.GetEngineType: TDbEngineType;
begin
  Result := deSQLite;
end;

function TSqliteDialect.GetMasterTableRef(const ASchema: string): string; inline;
var
  S: string;
begin
  S := Trim(ASchema);
  if (S = '') or SameText(S, 'main') then
    Result := 'sqlite_master'
  else if SameText(S, 'temp') then
    Result := 'sqlite_temp_master'
  else
    Result := QuoteIdent(S) + '.sqlite_master';
end;

function TSqliteDialect.BuildPragmaPrefix(const ASchema: string): string; inline;
var
  S: string;
begin
  S := Trim(ASchema);
  if S <> '' then
    Result := 'PRAGMA ' + QuoteIdent(S) + '.'
  else
    Result := 'PRAGMA ';
end;

function TSqliteDialect.HasInlineAutoIncPk(const ATableDef: TTableDef;
  out APkColIdx: Integer): Boolean;
var
  I, PkCount: Integer;
begin
  Result := False;
  APkColIdx := -1;
  PkCount := 0;

  for I := 0 to High(ATableDef.Columns) do
  begin
    if ATableDef.Columns[I].IsPrimaryKey then
    begin
      Inc(PkCount);
      APkColIdx := I;
    end;
  end;

  if (PkCount = 1) and (APkColIdx >= 0) and ATableDef.Columns[APkColIdx].IsAutoIncrement then
    Result := True;
end;

function TSqliteDialect.BuildColumnDefinition(const ACol: TColumnMeta): string;
begin
  if ACol.IsPrimaryKey and ACol.IsAutoIncrement then
  begin
    Result := QuoteIdent(ACol.Name) + ' INTEGER PRIMARY KEY AUTOINCREMENT';
    if not ACol.IsNullable then
      Result := Result + ' NOT NULL';
    Exit;
  end;

  Result := inherited BuildColumnDefinition(ACol);
end;

function TSqliteDialect.BuildAlterColumnClause(const AOldCol,
  ANewCol: TColumnMeta): string;
begin
  // SQLite tidak mendukung ALTER TABLE ... ALTER COLUMN secara native
  Result := '';
end;

function TSqliteDialect.BuildExplainQuery(const ASql: string): string;
begin
  Result := 'EXPLAIN QUERY PLAN ' + Trim(ASql);
end;

function TSqliteDialect.ListDatabases(const AConn: IDbConnection): TStringArray;
var
  RS: IDbResultSet;
  Affected, I, N: Int64;
  Elapsed: Double;
begin
  Result := nil;
  if (AConn = nil) or (not AConn.IsConnected) then
    Exit;

  RS := AConn.ExecuteQuery('PRAGMA database_list;', Affected, Elapsed);
  if (RS = nil) or (RS.FieldCount < 2) then
    Exit;

  N := RS.RowCount;
  if N <= 0 then
    Exit;

  // Kolom PRAGMA database_list: 0=seq, 1=name, 2=file
  SetLength(Result, N);
  for I := 0 to N - 1 do
    Result[I] := RS.GetString(I, 1);
end;

function TSqliteDialect.ListSchemas(const AConn: IDbConnection): TStringArray;
begin
  Result := ListDatabases(AConn);
  if Length(Result) = 0 then
  begin
    SetLength(Result, 1);
    Result[0] := 'main';
  end;
end;

function TSqliteDialect.ListTables(const AConn: IDbConnection;
  const ASchema: string): TTableMetaArray;
var
  Sql, EffSchema: string;
  RS: IDbResultSet;
  Affected, I, N: Int64;
  Elapsed: Double;
begin
  Result := nil;
  if (AConn = nil) or (not AConn.IsConnected) then
    Exit;

  EffSchema := Trim(ASchema);
  if EffSchema = '' then
    EffSchema := 'main';

  Sql :=
    'SELECT name FROM ' + GetMasterTableRef(EffSchema) +
    ' WHERE type = ''table'' AND name NOT LIKE ''sqlite_%''' +
    ' ORDER BY name COLLATE NOCASE ASC;';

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
    Result[I].Engine         := 'SQLite';
    Result[I].Tablespace     := EffSchema;
    Result[I].EstRows        := -1;
    Result[I].TableSizeBytes := -1;
    Result[I].IndexSizeBytes := -1;
    Result[I].IsView         := False;
  end;
end;

function TSqliteDialect.ListViews(const AConn: IDbConnection;
  const ASchema: string): TStringArray;
var
  Sql: string;
begin
  Sql :=
    'SELECT name FROM ' + GetMasterTableRef(ASchema) +
    ' WHERE type = ''view''' +
    ' ORDER BY name COLLATE NOCASE ASC;';
  Result := ExecSingleColumnList(AConn, Sql);
end;

function TSqliteDialect.ListFunctions(const AConn: IDbConnection;
  const ASchema: string): TStringArray;
begin
  // SQLite tidak menyimpan stored function/procedure di katalog skema
  Result := nil;
end;

function TSqliteDialect.GetTableInfo(const AConn: IDbConnection;
  const ASchema, ATable: string): TTableMeta;
var
  EffSchema, Sql, PkList: string;
  RS: IDbResultSet;
  Affected, I: Int64;
  Elapsed: Double;
begin
  Result := Default(TTableMeta);
  EffSchema := Trim(ASchema);
  if EffSchema = '' then
    EffSchema := 'main';

  Result.Schema         := EffSchema;
  Result.Name           := ATable;
  Result.Engine         := 'SQLite';
  Result.Tablespace     := EffSchema;
  Result.EstRows        := -1;
  Result.TableSizeBytes := -1;
  Result.IndexSizeBytes := -1;

  if (AConn = nil) or (not AConn.IsConnected) or (Trim(ATable) = '') then
    Exit;

  // 1. Cek apakah objek bertipe table atau view
  Sql := Format(
    'SELECT type FROM %s WHERE name = %s LIMIT 1;',
    [GetMasterTableRef(EffSchema), EscapeLiteral(ATable)]
  );
  RS := AConn.ExecuteQuery(Sql, Affected, Elapsed);
  if (RS <> nil) and (RS.RowCount > 0) then
    Result.IsView := SameText(RS.GetString(0, 0), 'view');

  // 2. Ambil daftar kolom Primary Key dari PRAGMA table_info
  if not Result.IsView then
  begin
    Sql := BuildPragmaPrefix(EffSchema) + 'table_info(' + QuoteIdent(ATable) + ');';
    RS := AConn.ExecuteQuery(Sql, Affected, Elapsed);
    if RS <> nil then
    begin
      PkList := '';
      for I := 0 to RS.RowCount - 1 do
      begin
        if StrToIntDef(RS.GetString(I, 5), 0) > 0 then
        begin
          if PkList <> '' then
            PkList := PkList + ', ';
          PkList := PkList + RS.GetString(I, 1);
        end;
      end;
      Result.PrimaryKey := PkList;
    end;
  end;

  // 3. Estimasi/hitungan baris tabel lokal
  try
    Sql := BuildCountQuery(EffSchema, ATable, '');
    RS := AConn.ExecuteQuery(Sql, Affected, Elapsed);
    if (RS <> nil) and (RS.RowCount > 0) then
      Result.EstRows := StrToInt64Def(RS.GetString(0, 0), -1);
  except
    Result.EstRows := -1;
  end;
end;

function TSqliteDialect.DescribeTable(const AConn: IDbConnection;
  const ASchema, ATable: string): TTableDef;
var
  EffSchema, Sql, CreateSqlUpper, PkColsStr, IdxName, IdxOrigin: string;
  RS, RSIdxInfo: IDbResultSet;
  Affected, I, J, N, IdxCount: Int64;
  Elapsed: Double;
  HasAutoIncKeyword: Boolean;
  CurFkId, LastFkId, FkCount, FkColCount: Integer;
begin
  Result := Default(TTableDef);
  EffSchema := Trim(ASchema);
  if EffSchema = '' then
    EffSchema := 'main';

  Result.Meta.Schema         := EffSchema;
  Result.Meta.Name           := ATable;
  Result.Meta.Engine         := 'SQLite';
  Result.Meta.Tablespace     := EffSchema;
  Result.Meta.EstRows        := -1;
  Result.Meta.TableSizeBytes := -1;
  Result.Meta.IndexSizeBytes := -1;

  if (AConn = nil) or (not AConn.IsConnected) or (Trim(ATable) = '') then
    Exit;

  // 1. Ambil DDL asli dari sqlite_master untuk deteksi AUTOINCREMENT & tipe objek
  CreateSqlUpper := '';
  Sql := Format(
    'SELECT type, sql FROM %s WHERE name = %s LIMIT 1;',
    [GetMasterTableRef(EffSchema), EscapeLiteral(ATable)]
  );
  RS := AConn.ExecuteQuery(Sql, Affected, Elapsed);
  if (RS <> nil) and (RS.RowCount > 0) then
  begin
    Result.Meta.IsView := SameText(RS.GetString(0, 0), 'view');
    CreateSqlUpper := UpperCase(RS.GetString(0, 1));
  end;
  HasAutoIncKeyword := Pos('AUTOINCREMENT', CreateSqlUpper) > 0;

  // 2. Kolom via PRAGMA table_info (0=cid, 1=name, 2=type, 3=notnull, 4=dflt_value, 5=pk)
  Sql := BuildPragmaPrefix(EffSchema) + 'table_info(' + QuoteIdent(ATable) + ');';
  RS := AConn.ExecuteQuery(Sql, Affected, Elapsed);
  if (RS <> nil) and (RS.RowCount > 0) then
  begin
    N := RS.RowCount;
    SetLength(Result.Columns, N);
    PkColsStr := '';
    for I := 0 to N - 1 do
    begin
      Result.Columns[I] := Default(TColumnMeta);
      Result.Columns[I].Name         := RS.GetString(I, 1);
      Result.Columns[I].RawTypeName  := RS.GetString(I, 2);
      Result.Columns[I].FieldType    := NormalizeFieldType(Result.Columns[I].RawTypeName);
      Result.Columns[I].IsNullable   := StrToIntDef(RS.GetString(I, 3), 0) = 0;
      if not RS.IsNull(I, 4) then
        Result.Columns[I].DefaultValue := RS.GetString(I, 4);
      Result.Columns[I].IsPrimaryKey := StrToIntDef(RS.GetString(I, 5), 0) > 0;
      Result.Columns[I].IsAutoIncrement :=
        HasAutoIncKeyword and
        Result.Columns[I].IsPrimaryKey and
        SameText(Trim(Result.Columns[I].RawTypeName), 'INTEGER');

      if Result.Columns[I].IsPrimaryKey then
      begin
        if PkColsStr <> '' then
          PkColsStr := PkColsStr + ', ';
        PkColsStr := PkColsStr + Result.Columns[I].Name;
      end;
    end;
    Result.Meta.PrimaryKey := PkColsStr;
  end;

  if Result.Meta.IsView then
    Exit;

  // 3. Indeks via PRAGMA index_list + PRAGMA index_info
  Sql := BuildPragmaPrefix(EffSchema) + 'index_list(' + QuoteIdent(ATable) + ');';
  RS := AConn.ExecuteQuery(Sql, Affected, Elapsed);
  if (RS <> nil) and (RS.RowCount > 0) then
  begin
    N := RS.RowCount;
    SetLength(Result.Indexes, N);
    IdxCount := 0;
    for I := 0 to N - 1 do
    begin
      // 0=seq, 1=name, 2=unique, 3=origin ('c','u','pk'), 4=partial
      IdxName := RS.GetString(I, 1);
      IdxOrigin := '';
      if RS.FieldCount > 3 then
        IdxOrigin := RS.GetString(I, 3);

      Result.Indexes[IdxCount] := Default(TIndexMeta);
      Result.Indexes[IdxCount].Name      := IdxName;
      Result.Indexes[IdxCount].IsUnique  := StrToIntDef(RS.GetString(I, 2), 0) <> 0;
      Result.Indexes[IdxCount].IsPrimary := SameText(IdxOrigin, 'pk');
      Result.Indexes[IdxCount].IndexType := 'BTREE';

      RSIdxInfo := AConn.ExecuteQuery(
        BuildPragmaPrefix(EffSchema) + 'index_info(' + QuoteIdent(IdxName) + ');',
        Affected, Elapsed
      );
      if (RSIdxInfo <> nil) and (RSIdxInfo.RowCount > 0) then
      begin
        SetLength(Result.Indexes[IdxCount].Columns, RSIdxInfo.RowCount);
        for J := 0 to RSIdxInfo.RowCount - 1 do
          Result.Indexes[IdxCount].Columns[J] := RSIdxInfo.GetString(J, 2);
      end;

      Inc(IdxCount);
    end;
    SetLength(Result.Indexes, IdxCount);
  end;

  // 4. Foreign Keys via PRAGMA foreign_key_list
  // Kolom: 0=id, 1=seq, 2=table, 3=from, 4=to, 5=on_update, 6=on_delete, 7=match
  Sql := BuildPragmaPrefix(EffSchema) + 'foreign_key_list(' + QuoteIdent(ATable) + ');';
  RS := AConn.ExecuteQuery(Sql, Affected, Elapsed);
  if (RS <> nil) and (RS.RowCount > 0) then
  begin
    FkCount := 0;
    LastFkId := -1;
    for I := 0 to RS.RowCount - 1 do
    begin
      CurFkId := StrToIntDef(RS.GetString(I, 0), 0);
      if (FkCount = 0) or (CurFkId <> LastFkId) then
      begin
        SetLength(Result.ForeignKeys, FkCount + 1);
        Result.ForeignKeys[FkCount] := Default(TForeignKeyMeta);
        Result.ForeignKeys[FkCount].Name      := Format('fk_%s_%d', [ATable, CurFkId]);
        Result.ForeignKeys[FkCount].RefSchema := EffSchema;
        Result.ForeignKeys[FkCount].RefTable  := RS.GetString(I, 2);
        Result.ForeignKeys[FkCount].OnUpdate  := RS.GetString(I, 5);
        Result.ForeignKeys[FkCount].OnDelete  := RS.GetString(I, 6);
        LastFkId := CurFkId;
        Inc(FkCount);
      end;

      FkColCount := Length(Result.ForeignKeys[FkCount - 1].Columns);
      SetLength(Result.ForeignKeys[FkCount - 1].Columns, FkColCount + 1);
      Result.ForeignKeys[FkCount - 1].Columns[FkColCount] := RS.GetString(I, 3);

      if not RS.IsNull(I, 4) then
      begin
        SetLength(Result.ForeignKeys[FkCount - 1].RefColumns, FkColCount + 1);
        Result.ForeignKeys[FkCount - 1].RefColumns[FkColCount] := RS.GetString(I, 4);
      end;
    end;
  end;
end;

function TSqliteDialect.GenerateCreateTableDDL(const ATableDef: TTableDef): string;
var
  CleanDef: TTableDef;
  InlinePkIdx: Integer;
begin
  // Hindari klausa PRIMARY KEY ganda jika sudah didefinisikan inline dengan AUTOINCREMENT
  if HasInlineAutoIncPk(ATableDef, InlinePkIdx) then
  begin
    CleanDef := ATableDef;
    CleanDef.Columns := Copy(ATableDef.Columns);
    CleanDef.Columns[InlinePkIdx].IsPrimaryKey := False;
    Result := inherited GenerateCreateTableDDL(CleanDef);
    // Sisipkan kembali definisi inline PK AUTOINCREMENT pada kolom terkait
    Result := StringReplace(
      Result,
      '  ' + BuildColumnDefinition(CleanDef.Columns[InlinePkIdx]),
      '  ' + BuildColumnDefinition(ATableDef.Columns[InlinePkIdx]),
      []
    );
  end
  else
    Result := inherited GenerateCreateTableDDL(ATableDef);
end;

end.

