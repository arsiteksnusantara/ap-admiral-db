unit uDialectPostgres;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, uDbTypes, uDbInterfaces, uDialectBase;

type
  // =========================================================================
  // DIALEK POSTGRESQL (PURE FPC, ZERO LCL)
  // Menggunakan pg_catalog langsung untuk performa inspeksi maksimal,
  // serta generasi DDL lengkap & skrip ALTER TABLE untuk Visual Designer
  // =========================================================================
  TPostgresDialect = class(TBaseDialect)
  private
    function ResolveSchema(const AConn: IDbConnection;
      const ASchema: string): string; inline;
    function JoinQuotedIdents(const AIdents: TStringArray): string;
    function BuildFkClause(const AFk: TForeignKeyMeta): string;
    class function MapFkAction(const ACode: string): string; inline;
    class function ExtractPkColumns(const ACols: TColumnMetaArray): TStringArray;
    class function FindPkConstraintName(const ADef: TTableDef): string;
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
    function GetEngineType: TDbEngineType; override;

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

    // Utilitas DDL tambahan untuk Visual Table Designer (PostgreSQL)
    function BuildCreateIndexDDL(const ASchema, ATable: string;
      const AIdx: TIndexMeta): string;
    function BuildDropIndexDDL(const ASchema, AIndexName: string): string;
    function BuildAddForeignKeyDDL(const ASchema, ATable: string;
      const AFk: TForeignKeyMeta): string;
    function BuildDropForeignKeyDDL(const ASchema, ATable,
      AFkName: string): string;
    function BuildDropTableDDL(const ASchema, ATable: string;
      AIfExists: Boolean = True): string;
    function BuildAlterTableScript(const AOldDef, ANewDef: TTableDef): string;
  end;

implementation

{ TPostgresDialect }

function TPostgresDialect.GetEngineType: TDbEngineType;
begin
  Result := dePostgreSQL;
end;

function TPostgresDialect.ResolveSchema(const AConn: IDbConnection;
  const ASchema: string): string; inline;
begin
  Result := Trim(ASchema);
  if (Result = '') and (AConn <> nil) then
    Result := Trim(AConn.GetProfile.Schema);
  if Result = '' then
    Result := 'public';
end;

function TPostgresDialect.JoinQuotedIdents(const AIdents: TStringArray): string;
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

function TPostgresDialect.BuildFkClause(const AFk: TForeignKeyMeta): string;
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
  if (ActStr <> '') and (ActStr <> 'NO ACTION') then
    Result := Result + ' ON UPDATE ' + ActStr;

  ActStr := UpperCase(Trim(AFk.OnDelete));
  if (ActStr <> '') and (ActStr <> 'NO ACTION') then
    Result := Result + ' ON DELETE ' + ActStr;
end;

class function TPostgresDialect.MapFkAction(const ACode: string): string; inline;
begin
  if ACode = '' then
    Exit('NO ACTION');
  case ACode[1] of
    'a', 'A': Result := 'NO ACTION';
    'r', 'R': Result := 'RESTRICT';
    'c', 'C': Result := 'CASCADE';
    'n', 'N': Result := 'SET NULL';
    'd', 'D': Result := 'SET DEFAULT';
  else
    Result := 'NO ACTION';
  end;
end;

class function TPostgresDialect.ExtractPkColumns(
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

class function TPostgresDialect.FindPkConstraintName(const ADef: TTableDef): string;
var
  I: Integer;
begin
  for I := 0 to High(ADef.Indexes) do
    if ADef.Indexes[I].IsPrimary and (Trim(ADef.Indexes[I].Name) <> '') then
      Exit(Trim(ADef.Indexes[I].Name));

  // Fallback nama konvensi bawaan PostgreSQL
  Result := Trim(ADef.Meta.Name) + '_pkey';
end;

class function TPostgresDialect.StringArraysEqual(const A, B: TStringArray): Boolean;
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

class function TPostgresDialect.ColumnsMetaEqual(const A, B: TColumnMeta): Boolean; inline;
begin
  Result :=
    SameText(Trim(A.Name), Trim(B.Name)) and
    SameText(Trim(A.RawTypeName), Trim(B.RawTypeName)) and
    (A.IsNullable = B.IsNullable) and
    (Trim(A.DefaultValue) = Trim(B.DefaultValue)) and
    (A.IsAutoIncrement = B.IsAutoIncrement);
end;

class function TPostgresDialect.IndexesMetaEqual(const A, B: TIndexMeta): Boolean;
begin
  Result :=
    SameText(Trim(A.Name), Trim(B.Name)) and
    (A.IsUnique = B.IsUnique) and
    (A.IsPrimary = B.IsPrimary) and
    SameText(Trim(A.IndexType), Trim(B.IndexType)) and
    StringArraysEqual(A.Columns, B.Columns);
end;

class function TPostgresDialect.ForeignKeyEqual(const A, B: TForeignKeyMeta): Boolean;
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

class function TPostgresDialect.FindColumnByName(const ACols: TColumnMetaArray;
  const AName: string): Integer;
var
  I: Integer;
begin
  for I := 0 to High(ACols) do
    if SameText(Trim(ACols[I].Name), Trim(AName)) then
      Exit(I);
  Result := -1;
end;

class function TPostgresDialect.FindIndexByName(const AIndexes: TIndexMetaArray;
  const AName: string): Integer;
var
  I: Integer;
begin
  for I := 0 to High(AIndexes) do
    if SameText(Trim(AIndexes[I].Name), Trim(AName)) then
      Exit(I);
  Result := -1;
end;

class function TPostgresDialect.FindForeignKeyByName(
  const AFks: TForeignKeyMetaArray; const AName: string): Integer;
var
  I: Integer;
begin
  for I := 0 to High(AFks) do
    if SameText(Trim(AFks[I].Name), Trim(AName)) then
      Exit(I);
  Result := -1;
end;

function TPostgresDialect.BuildColumnDefinition(const ACol: TColumnMeta): string;
var
  TypeStr, UpperType: string;
begin
  TypeStr := Trim(ACol.RawTypeName);
  if TypeStr = '' then
    TypeStr := 'text';

  UpperType := UpperCase(TypeStr);
  Result := QuoteIdent(Trim(ACol.Name)) + ' ' + TypeStr;

  if ACol.IsAutoIncrement and (Pos('SERIAL', UpperType) = 0) then
    Result := Result + ' GENERATED BY DEFAULT AS IDENTITY'
  else
  begin
    if not ACol.IsNullable then
      Result := Result + ' NOT NULL';
    if Trim(ACol.DefaultValue) <> '' then
      Result := Result + ' DEFAULT ' + Trim(ACol.DefaultValue);
  end;
end;

function TPostgresDialect.BuildAlterColumnClause(const AOldCol,
  ANewCol: TColumnMeta): string;
var
  ColIdent, Part: string;

  procedure AppendPart(const S: string);
  begin
    if Result <> '' then
      Result := Result + ', ';
    Result := Result + S;
  end;

begin
  Result := '';
  ColIdent := QuoteIdent(Trim(ANewCol.Name));

  if not SameText(Trim(AOldCol.RawTypeName), Trim(ANewCol.RawTypeName)) then
    AppendPart('ALTER COLUMN ' + ColIdent + ' TYPE ' + Trim(ANewCol.RawTypeName));

  if AOldCol.IsNullable <> ANewCol.IsNullable then
  begin
    if ANewCol.IsNullable then
      Part := 'DROP NOT NULL'
    else
      Part := 'SET NOT NULL';
    AppendPart('ALTER COLUMN ' + ColIdent + ' ' + Part);
  end;

  if Trim(AOldCol.DefaultValue) <> Trim(ANewCol.DefaultValue) then
  begin
    if Trim(ANewCol.DefaultValue) = '' then
      Part := 'DROP DEFAULT'
    else
      Part := 'SET DEFAULT ' + Trim(ANewCol.DefaultValue);
    AppendPart('ALTER COLUMN ' + ColIdent + ' ' + Part);
  end;
end;

function TPostgresDialect.ListDatabases(const AConn: IDbConnection): TStringArray;
begin
  Result := ExecSingleColumnList(
    AConn,
    'SELECT datname FROM pg_catalog.pg_database ' +
    'WHERE datistemplate = false ORDER BY datname ASC;'
  );
end;

function TPostgresDialect.ListSchemas(const AConn: IDbConnection): TStringArray;
begin
  Result := ExecSingleColumnList(
    AConn,
    'SELECT nspname FROM pg_catalog.pg_namespace ' +
    'WHERE nspname NOT LIKE ''pg_toast%'' ' +
    '  AND nspname NOT LIKE ''pg_temp_%'' ' +
    '  AND nspname NOT IN (''pg_catalog'', ''information_schema'') ' +
    'ORDER BY nspname ASC;'
  );
end;

function TPostgresDialect.ListTables(const AConn: IDbConnection;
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

  Sql := Format(
    'SELECT c.relname, pg_catalog.pg_get_userbyid(c.relowner),' +
    ' CASE WHEN c.reltuples < 0 THEN -1 ELSE c.reltuples::bigint END,' +
    ' pg_catalog.pg_table_size(c.oid), pg_catalog.pg_indexes_size(c.oid),' +
    ' COALESCE(ts.spcname, ''pg_default''),' +
    ' COALESCE(pg_catalog.obj_description(c.oid, ''pg_class''), '''') ' +
    'FROM pg_catalog.pg_class c ' +
    'JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace ' +
    'LEFT JOIN pg_catalog.pg_tablespace ts ON ts.oid = c.reltablespace ' +
    'WHERE n.nspname = %s AND c.relkind IN (''r'', ''p'') ' +
    'ORDER BY c.relname ASC;',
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
    Result[I].Engine         := 'PostgreSQL';
    Result[I].Owner          := RS.GetString(I, 1);
    Result[I].EstRows        := StrToInt64Def(RS.GetString(I, 2), -1);
    Result[I].TableSizeBytes := StrToInt64Def(RS.GetString(I, 3), -1);
    Result[I].IndexSizeBytes := StrToInt64Def(RS.GetString(I, 4), -1);
    Result[I].Tablespace     := RS.GetString(I, 5);
    Result[I].Comment        := RS.GetString(I, 6);
    Result[I].IsView         := False;
  end;
end;

function TPostgresDialect.ListViews(const AConn: IDbConnection;
  const ASchema: string): TStringArray;
var
  EffSchema, Sql: string;
begin
  EffSchema := ResolveSchema(AConn, ASchema);
  Sql := Format(
    'SELECT c.relname FROM pg_catalog.pg_class c ' +
    'JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace ' +
    'WHERE n.nspname = %s AND c.relkind IN (''v'', ''m'') ' +
    'ORDER BY c.relname ASC;',
    [EscapeLiteral(EffSchema)]
  );
  Result := ExecSingleColumnList(AConn, Sql);
end;

function TPostgresDialect.ListFunctions(const AConn: IDbConnection;
  const ASchema: string): TStringArray;
var
  EffSchema, Sql: string;
begin
  EffSchema := ResolveSchema(AConn, ASchema);
  Sql := Format(
    'SELECT p.proname || ''('' || pg_catalog.pg_get_function_identity_arguments(p.oid) || '')'' ' +
    'FROM pg_catalog.pg_proc p ' +
    'JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace ' +
    'WHERE n.nspname = %s ' +
    'ORDER BY p.proname ASC;',
    [EscapeLiteral(EffSchema)]
  );
  Result := ExecSingleColumnList(AConn, Sql);
end;

function TPostgresDialect.GetTableInfo(const AConn: IDbConnection;
  const ASchema, ATable: string): TTableMeta;
var
  EffSchema, Sql, RelKind, PkList: string;
  RS: IDbResultSet;
  Affected, I: Int64;
  Elapsed: Double;
begin
  Result := Default(TTableMeta);
  EffSchema := ResolveSchema(AConn, ASchema);
  Result.Schema         := EffSchema;
  Result.Name           := ATable;
  Result.Engine         := 'PostgreSQL';
  Result.Tablespace     := 'pg_default';
  Result.EstRows        := -1;
  Result.TableSizeBytes := -1;
  Result.IndexSizeBytes := -1;

  if (AConn = nil) or (not AConn.IsConnected) or (Trim(ATable) = '') then
    Exit;

  Sql := Format(
    'SELECT c.relkind, pg_catalog.pg_get_userbyid(c.relowner),' +
    ' CASE WHEN c.reltuples < 0 THEN -1 ELSE c.reltuples::bigint END,' +
    ' pg_catalog.pg_table_size(c.oid), pg_catalog.pg_indexes_size(c.oid),' +
    ' COALESCE(ts.spcname, ''pg_default''),' +
    ' COALESCE(pg_catalog.obj_description(c.oid, ''pg_class''), '''') ' +
    'FROM pg_catalog.pg_class c ' +
    'JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace ' +
    'LEFT JOIN pg_catalog.pg_tablespace ts ON ts.oid = c.reltablespace ' +
    'WHERE n.nspname = %s AND c.relname = %s AND c.relkind IN (''r'', ''p'', ''v'', ''m'') ' +
    'LIMIT 1;',
    [EscapeLiteral(EffSchema), EscapeLiteral(ATable)]
  );
  RS := AConn.ExecuteQuery(Sql, Affected, Elapsed);
  if (RS <> nil) and (RS.RowCount > 0) then
  begin
    RelKind := RS.GetString(0, 0);
    Result.IsView         := (RelKind = 'v') or (RelKind = 'm');
    Result.Owner          := RS.GetString(0, 1);
    Result.EstRows        := StrToInt64Def(RS.GetString(0, 2), -1);
    Result.TableSizeBytes := StrToInt64Def(RS.GetString(0, 3), -1);
    Result.IndexSizeBytes := StrToInt64Def(RS.GetString(0, 4), -1);
    Result.Tablespace     := RS.GetString(0, 5);
    Result.Comment        := RS.GetString(0, 6);
  end;

  if not Result.IsView then
  begin
    Sql := Format(
      'SELECT a.attname ' +
      'FROM pg_catalog.pg_index i ' +
      'JOIN pg_catalog.pg_class c ON c.oid = i.indrelid ' +
      'JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace ' +
      'JOIN LATERAL unnest(i.indkey) WITH ORDINALITY AS k(attnum, ord) ON true ' +
      'JOIN pg_catalog.pg_attribute a ON a.attrelid = c.oid AND a.attnum = k.attnum ' +
      'WHERE n.nspname = %s AND c.relname = %s AND i.indisprimary = true ' +
      'ORDER BY k.ord ASC;',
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

function TPostgresDialect.DescribeTable(const AConn: IDbConnection;
  const ASchema, ATable: string): TTableDef;
var
  EffSchema, Sql, DefVal, IdentityFlag, CurName, LastName: string;
  RS: IDbResultSet;
  Affected, I, N: Int64;
  Elapsed: Double;
  IdxCount, IdxColCount, FkCount, FkColCount: Integer;
begin
  Result := Default(TTableDef);
  EffSchema := ResolveSchema(AConn, ASchema);
  if (AConn = nil) or (not AConn.IsConnected) or (Trim(ATable) = '') then
    Exit;

  // 1. Metadata dasar tabel
  Result.Meta := GetTableInfo(AConn, EffSchema, ATable);

  // 2. Definisi kolom via pg_attribute + pg_attrdef + pg_index (PK)
  Sql := Format(
    'SELECT a.attname, pg_catalog.format_type(a.atttypid, a.atttypmod),' +
    ' a.attnotnull, pg_catalog.pg_get_expr(ad.adbin, ad.adrelid),' +
    ' COALESCE(a.attidentity::text, ''''),' +
    ' EXISTS (' +
    '   SELECT 1 FROM pg_catalog.pg_index i ' +
    '   WHERE i.indrelid = c.oid AND i.indisprimary AND a.attnum = ANY(i.indkey)' +
    ' ),' +
    ' COALESCE(pg_catalog.col_description(c.oid, a.attnum), '''') ' +
    'FROM pg_catalog.pg_attribute a ' +
    'JOIN pg_catalog.pg_class c ON c.oid = a.attrelid ' +
    'JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace ' +
    'LEFT JOIN pg_catalog.pg_attrdef ad ON ad.adrelid = a.attrelid AND ad.adnum = a.attnum ' +
    'WHERE n.nspname = %s AND c.relname = %s AND a.attnum > 0 AND NOT a.attisdropped ' +
    'ORDER BY a.attnum ASC;',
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
      Result.Columns[I].Name        := RS.GetString(I, 0);
      Result.Columns[I].RawTypeName := RS.GetString(I, 1);
      Result.Columns[I].FieldType   := NormalizeFieldType(Result.Columns[I].RawTypeName);
      Result.Columns[I].IsNullable  := not SameText(RS.GetString(I, 2), 't');

      DefVal := '';
      if not RS.IsNull(I, 3) then
        DefVal := RS.GetString(I, 3);
      Result.Columns[I].DefaultValue := DefVal;

      IdentityFlag := RS.GetString(I, 4);
      Result.Columns[I].IsAutoIncrement :=
        (IdentityFlag = 'a') or (IdentityFlag = 'd') or
        (Pos('nextval(', LowerCase(DefVal)) > 0);
      Result.Columns[I].IsPrimaryKey := SameText(RS.GetString(I, 5), 't');
      Result.Columns[I].Comment      := RS.GetString(I, 6);
    end;
  end;

  if Result.Meta.IsView then
    Exit;

  // 3. Indeks via pg_index + pg_am
  Sql := Format(
    'SELECT ic.relname, i.indisunique, i.indisprimary, UPPER(am.amname), a.attname ' +
    'FROM pg_catalog.pg_index i ' +
    'JOIN pg_catalog.pg_class tc ON tc.oid = i.indrelid ' +
    'JOIN pg_catalog.pg_namespace n ON n.oid = tc.relnamespace ' +
    'JOIN pg_catalog.pg_class ic ON ic.oid = i.indexrelid ' +
    'JOIN pg_catalog.pg_am am ON am.oid = ic.relam ' +
    'JOIN LATERAL unnest(i.indkey) WITH ORDINALITY AS k(attnum, ord) ON true ' +
    'JOIN pg_catalog.pg_attribute a ON a.attrelid = tc.oid AND a.attnum = k.attnum ' +
    'WHERE n.nspname = %s AND tc.relname = %s ' +
    'ORDER BY ic.relname ASC, k.ord ASC;',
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
        Result.Indexes[IdxCount].IsUnique  := SameText(RS.GetString(I, 1), 't');
        Result.Indexes[IdxCount].IsPrimary := SameText(RS.GetString(I, 2), 't');
        Result.Indexes[IdxCount].IndexType := RS.GetString(I, 3);
        LastName := CurName;
        Inc(IdxCount);
      end;

      IdxColCount := Length(Result.Indexes[IdxCount - 1].Columns);
      SetLength(Result.Indexes[IdxCount - 1].Columns, IdxColCount + 1);
      Result.Indexes[IdxCount - 1].Columns[IdxColCount] := RS.GetString(I, 4);
    end;
  end;

  // 4. Foreign Keys via pg_constraint (contype = 'f')
  Sql := Format(
    'SELECT con.conname, la.attname, fn.nspname, fc.relname, fa.attname,' +
    ' con.confupdtype::text, con.confdeltype::text ' +
    'FROM pg_catalog.pg_constraint con ' +
    'JOIN pg_catalog.pg_class lc ON lc.oid = con.conrelid ' +
    'JOIN pg_catalog.pg_namespace ln ON ln.oid = lc.relnamespace ' +
    'JOIN pg_catalog.pg_class fc ON fc.oid = con.confrelid ' +
    'JOIN pg_catalog.pg_namespace fn ON fn.oid = fc.relnamespace ' +
    'JOIN LATERAL unnest(con.conkey, con.confkey) WITH ORDINALITY AS k(lnum, fnum, ord) ON true ' +
    'JOIN pg_catalog.pg_attribute la ON la.attrelid = lc.oid AND la.attnum = k.lnum ' +
    'JOIN pg_catalog.pg_attribute fa ON fa.attrelid = fc.oid AND fa.attnum = k.fnum ' +
    'WHERE ln.nspname = %s AND lc.relname = %s AND con.contype = ''f'' ' +
    'ORDER BY con.conname ASC, k.ord ASC;',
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
        Result.ForeignKeys[FkCount].OnUpdate  := MapFkAction(RS.GetString(I, 5));
        Result.ForeignKeys[FkCount].OnDelete  := MapFkAction(RS.GetString(I, 6));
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

function TPostgresDialect.GenerateCreateTableDDL(const ATableDef: TTableDef): string;
var
  SB: TStringBuilder;
  I: Integer;
  FirstItem: Boolean;
  PkCols: TStringArray;
  EffSchema, TblRef, FkClause, IdxSql: string;
begin
  EffSchema := Trim(ATableDef.Meta.Schema);
  if EffSchema = '' then
    EffSchema := 'public';

  TblRef := QuoteQualifiedName(EffSchema, Trim(ATableDef.Meta.Name));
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

    SB.Append(LineEnding).Append(');');

    // Indeks non-PK
    for I := 0 to High(ATableDef.Indexes) do
    begin
      IdxSql := BuildCreateIndexDDL(EffSchema, ATableDef.Meta.Name, ATableDef.Indexes[I]);
      if IdxSql <> '' then
        SB.Append(LineEnding).Append(IdxSql);
    end;

    // Komentar tabel & kolom
    if Trim(ATableDef.Meta.Comment) <> '' then
      SB.Append(LineEnding).Append('COMMENT ON TABLE ').Append(TblRef)
        .Append(' IS ').Append(EscapeLiteral(ATableDef.Meta.Comment)).Append(';');

    for I := 0 to High(ATableDef.Columns) do
    begin
      if Trim(ATableDef.Columns[I].Comment) <> '' then
        SB.Append(LineEnding).Append('COMMENT ON COLUMN ').Append(TblRef)
          .Append('.').Append(QuoteIdent(Trim(ATableDef.Columns[I].Name)))
          .Append(' IS ').Append(EscapeLiteral(ATableDef.Columns[I].Comment)).Append(';');
    end;

    Result := SB.ToString;
  finally
    SB.Free;
  end;
end;

function TPostgresDialect.BuildCreateIndexDDL(const ASchema, ATable: string;
  const AIdx: TIndexMeta): string;
var
  TblRef, IdxMethod: string;
begin
  Result := '';
  if AIdx.IsPrimary or (Trim(AIdx.Name) = '') or (Length(AIdx.Columns) = 0) then
    Exit;

  TblRef := QuoteQualifiedName(ASchema, Trim(ATable));
  if AIdx.IsUnique then
    Result := 'CREATE UNIQUE INDEX IF NOT EXISTS '
  else
    Result := 'CREATE INDEX IF NOT EXISTS ';

  Result := Result + QuoteIdent(Trim(AIdx.Name)) + ' ON ' + TblRef;

  IdxMethod := LowerCase(Trim(AIdx.IndexType));
  if (IdxMethod <> '') and (IdxMethod <> 'btree') then
    Result := Result + ' USING ' + IdxMethod;

  Result := Result + ' (' + JoinQuotedIdents(AIdx.Columns) + ');';
end;

function TPostgresDialect.BuildDropIndexDDL(const ASchema,
  AIndexName: string): string;
begin
  if Trim(AIndexName) = '' then
    Exit('');
  Result := 'DROP INDEX IF EXISTS ' + QuoteQualifiedName(ASchema, Trim(AIndexName)) + ';';
end;

function TPostgresDialect.BuildAddForeignKeyDDL(const ASchema, ATable: string;
  const AFk: TForeignKeyMeta): string;
var
  FkClause: string;
begin
  FkClause := BuildFkClause(AFk);
  if (Trim(ATable) = '') or (FkClause = '') then
    Exit('');
  Result := 'ALTER TABLE ' + QuoteQualifiedName(ASchema, Trim(ATable)) +
    ' ADD ' + FkClause + ';';
end;

function TPostgresDialect.BuildDropForeignKeyDDL(const ASchema, ATable,
  AFkName: string): string;
begin
  if (Trim(ATable) = '') or (Trim(AFkName) = '') then
    Exit('');
  Result := 'ALTER TABLE ' + QuoteQualifiedName(ASchema, Trim(ATable)) +
    ' DROP CONSTRAINT IF EXISTS ' + QuoteIdent(Trim(AFkName)) + ';';
end;

function TPostgresDialect.BuildDropTableDDL(const ASchema, ATable: string;
  AIfExists: Boolean): string;
begin
  if Trim(ATable) = '' then
    Exit('');
  if AIfExists then
    Result := 'DROP TABLE IF EXISTS ' + QuoteQualifiedName(ASchema, Trim(ATable)) + ';'
  else
    Result := 'DROP TABLE ' + QuoteQualifiedName(ASchema, Trim(ATable)) + ';';
end;

function TPostgresDialect.BuildAlterTableScript(const AOldDef,
  ANewDef: TTableDef): string;
var
  EffSchema, CurTable, TblRef, AlterClause, Stmt, PkConstraint: string;
  OldPk, NewPk: TStringArray;
  PkChanged: Boolean;
  I, MatchIdx: Integer;
  SB: TStringBuilder;
begin
  EffSchema := Trim(ANewDef.Meta.Schema);
  if EffSchema = '' then
    EffSchema := Trim(AOldDef.Meta.Schema);
  if EffSchema = '' then
    EffSchema := 'public';

  CurTable := Trim(AOldDef.Meta.Name);
  OldPk := ExtractPkColumns(AOldDef.Columns);
  NewPk := ExtractPkColumns(ANewDef.Columns);
  PkChanged := not StringArraysEqual(OldPk, NewPk);

  SB := TStringBuilder.Create(512);
  try
    // 1. Rename tabel bila nama berubah (PostgreSQL RENAME TO memakai nama tanpa schema)
    if not SameText(CurTable, Trim(ANewDef.Meta.Name)) then
    begin
      SB.Append('ALTER TABLE ')
        .Append(QuoteQualifiedName(EffSchema, CurTable))
        .Append(' RENAME TO ')
        .Append(QuoteIdent(Trim(ANewDef.Meta.Name)))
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
      if AOldDef.Indexes[I].IsPrimary then
        Continue;
      MatchIdx := FindIndexByName(ANewDef.Indexes, AOldDef.Indexes[I].Name);
      if (MatchIdx < 0) or (not IndexesMetaEqual(AOldDef.Indexes[I], ANewDef.Indexes[MatchIdx])) then
      begin
        Stmt := BuildDropIndexDDL(EffSchema, AOldDef.Indexes[I].Name);
        if Stmt <> '' then
          SB.Append(Stmt).Append(LineEnding);
      end;
    end;

    // 4. Hapus Primary Key lama bila susunan PK berubah
    if PkChanged and (Length(OldPk) > 0) then
    begin
      PkConstraint := FindPkConstraintName(AOldDef);
      SB.Append('ALTER TABLE ').Append(TblRef)
        .Append(' DROP CONSTRAINT IF EXISTS ').Append(QuoteIdent(PkConstraint))
        .Append(';').Append(LineEnding);
    end;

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
      else
      begin
        if not ColumnsMetaEqual(AOldDef.Columns[MatchIdx], ANewDef.Columns[I]) then
        begin
          AlterClause := BuildAlterColumnClause(AOldDef.Columns[MatchIdx], ANewDef.Columns[I]);
          if AlterClause <> '' then
            SB.Append('ALTER TABLE ').Append(TblRef).Append(' ')
              .Append(AlterClause).Append(';').Append(LineEnding);
        end;
      end;

      // Perbarui komentar kolom jika berubah atau kolom baru memiliki komentar
      if ((MatchIdx < 0) and (Trim(ANewDef.Columns[I].Comment) <> '')) or
         ((MatchIdx >= 0) and (Trim(AOldDef.Columns[MatchIdx].Comment) <> Trim(ANewDef.Columns[I].Comment))) then
      begin
        SB.Append('COMMENT ON COLUMN ').Append(TblRef)
          .Append('.').Append(QuoteIdent(Trim(ANewDef.Columns[I].Name)))
          .Append(' IS ');
        if Trim(ANewDef.Columns[I].Comment) = '' then
          SB.Append('NULL;')
        else
          SB.Append(EscapeLiteral(ANewDef.Columns[I].Comment)).Append(';');
        SB.Append(LineEnding);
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
      if ANewDef.Indexes[I].IsPrimary then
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

    // 10. Perbarui komentar tabel jika berubah
    if Trim(AOldDef.Meta.Comment) <> Trim(ANewDef.Meta.Comment) then
    begin
      SB.Append('COMMENT ON TABLE ').Append(TblRef).Append(' IS ');
      if Trim(ANewDef.Meta.Comment) = '' then
        SB.Append('NULL;')
      else
        SB.Append(EscapeLiteral(ANewDef.Meta.Comment)).Append(';');
      SB.Append(LineEnding);
    end;

    Result := Trim(SB.ToString);
  finally
    SB.Free;
  end;
end;

end.
