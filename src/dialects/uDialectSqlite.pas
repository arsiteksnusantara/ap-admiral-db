unit uDialectSqlite;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, uDbTypes, uDbInterfaces, uDialectBase;

type
  // =========================================================================
  // DIALEK SQLITE 3 (PURE FPC, ZERO LCL)
  // Mendukung inspeksi PRAGMA/sqlite_master, EXPLAIN QUERY PLAN, DDL lengkap,
  // ALTER TABLE native, dan transactional table rebuild untuk Visual Designer
  // =========================================================================
  TSqliteDialect = class(TBaseDialect)
  private
    function GetMasterTableRef(const ASchema: string): string; inline;
    function BuildPragmaPrefix(const ASchema: string): string; inline;
    function HasInlineAutoIncPk(const ATableDef: TTableDef;
      out APkColIdx: Integer): Boolean;
    function IsInternalAutoIndex(const AIndexName: string): Boolean; inline;
    function JoinQuotedIdents(const AIdents: TStringArray): string;
    function GenerateCreateTableCore(const ATableDef: TTableDef): string;
    class function ColumnsMetaEqual(const A, B: TColumnMeta): Boolean; inline;
    class function IndexesMetaEqual(const A, B: TIndexMeta): Boolean;
    class function ForeignKeysEqual(const A, B: TForeignKeyMetaArray): Boolean;
    class function FindColumnByName(const ACols: TColumnMetaArray;
      const AName: string): Integer;
    class function FindIndexByName(const AIndexes: TIndexMetaArray;
      const AName: string): Integer;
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

    // Utilitas DDL tambahan untuk Visual Table Designer (SQLite 3)
    function BuildCreateIndexDDL(const ASchema, ATable: string;
      const AIdx: TIndexMeta): string;
    function BuildDropIndexDDL(const ASchema, AIndexName: string): string;
    function BuildDropTableDDL(const ASchema, ATable: string;
      AIfExists: Boolean = True): string;
    function BuildTableRebuildDDL(const AOldDef, ANewDef: TTableDef): string;
    function BuildAlterTableScript(const AOldDef, ANewDef: TTableDef): string;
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

function TSqliteDialect.IsInternalAutoIndex(const AIndexName: string): Boolean; inline;
begin
  Result := SameText(Copy(Trim(AIndexName), 1, 17), 'sqlite_autoindex_');
end;

function TSqliteDialect.JoinQuotedIdents(const AIdents: TStringArray): string;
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

class function TSqliteDialect.ColumnsMetaEqual(const A, B: TColumnMeta): Boolean; inline;
begin
  Result :=
    SameText(Trim(A.Name), Trim(B.Name)) and
    SameText(Trim(A.RawTypeName), Trim(B.RawTypeName)) and
    (A.IsNullable = B.IsNullable) and
    (Trim(A.DefaultValue) = Trim(B.DefaultValue)) and
    (A.IsPrimaryKey = B.IsPrimaryKey) and
    (A.IsAutoIncrement = B.IsAutoIncrement);
end;

class function TSqliteDialect.IndexesMetaEqual(const A, B: TIndexMeta): Boolean;
var
  I: Integer;
begin
  if (not SameText(Trim(A.Name), Trim(B.Name))) or
     (A.IsUnique <> B.IsUnique) or
     (A.IsPrimary <> B.IsPrimary) or
     (Length(A.Columns) <> Length(B.Columns)) then
    Exit(False);

  for I := 0 to High(A.Columns) do
    if not SameText(Trim(A.Columns[I]), Trim(B.Columns[I])) then
      Exit(False);

  Result := True;
end;

class function TSqliteDialect.ForeignKeysEqual(const A, B: TForeignKeyMetaArray): Boolean;
var
  I, J: Integer;
begin
  if Length(A) <> Length(B) then
    Exit(False);

  for I := 0 to High(A) do
  begin
    if (not SameText(Trim(A[I].RefTable), Trim(B[I].RefTable))) or
       (not SameText(Trim(A[I].OnUpdate), Trim(B[I].OnUpdate))) or
       (not SameText(Trim(A[I].OnDelete), Trim(B[I].OnDelete))) or
       (Length(A[I].Columns) <> Length(B[I].Columns)) or
       (Length(A[I].RefColumns) <> Length(B[I].RefColumns)) then
      Exit(False);

    for J := 0 to High(A[I].Columns) do
      if not SameText(Trim(A[I].Columns[J]), Trim(B[I].Columns[J])) then
        Exit(False);

    for J := 0 to High(A[I].RefColumns) do
      if not SameText(Trim(A[I].RefColumns[J]), Trim(B[I].RefColumns[J])) then
        Exit(False);
  end;

  Result := True;
end;

class function TSqliteDialect.FindColumnByName(const ACols: TColumnMetaArray;
  const AName: string): Integer;
var
  I: Integer;
begin
  for I := 0 to High(ACols) do
    if SameText(Trim(ACols[I].Name), Trim(AName)) then
      Exit(I);
  Result := -1;
end;

class function TSqliteDialect.FindIndexByName(const AIndexes: TIndexMetaArray;
  const AName: string): Integer;
var
  I: Integer;
begin
  for I := 0 to High(AIndexes) do
    if SameText(Trim(AIndexes[I].Name), Trim(AName)) then
      Exit(I);
  Result := -1;
end;

function TSqliteDialect.BuildColumnDefinition(const ACol: TColumnMeta): string;
var
  TypeStr, DefVal: string;
begin
  if ACol.IsPrimaryKey and ACol.IsAutoIncrement then
  begin
    Result := QuoteIdent(ACol.Name) + ' INTEGER PRIMARY KEY AUTOINCREMENT';
    if not ACol.IsNullable then
      Result := Result + ' NOT NULL';
    Exit;
  end;

  TypeStr := Trim(ACol.RawTypeName);
  if TypeStr = '' then
    TypeStr := 'TEXT';

  Result := QuoteIdent(ACol.Name) + ' ' + TypeStr;
  if not ACol.IsNullable then
    Result := Result + ' NOT NULL';

  DefVal := Trim(ACol.DefaultValue);
  if DefVal <> '' then
    Result := Result + ' DEFAULT ' + DefVal;
end;

function TSqliteDialect.BuildAlterColumnClause(const AOldCol,
  ANewCol: TColumnMeta): string;
begin
  // SQLite tidak mendukung ALTER TABLE ... ALTER COLUMN secara native;
  // gunakan BuildAlterTableScript / BuildTableRebuildDDL untuk modifikasi kolom.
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
type
  TPkEntry = record
    OrdPos: Integer;
    ColName: string;
  end;
var
  EffSchema, Sql, PkList: string;
  RS: IDbResultSet;
  Affected, I: Int64;
  Elapsed: Double;
  PkEntries: array of TPkEntry;
  PkCnt, J, K, PkOrd: Integer;
  TmpPk: TPkEntry;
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

  // 2. Ambil daftar kolom Primary Key terurut sesuai ordinal pk dari PRAGMA table_info
  if not Result.IsView then
  begin
    Sql := BuildPragmaPrefix(EffSchema) + 'table_info(' + QuoteIdent(ATable) + ');';
    RS := AConn.ExecuteQuery(Sql, Affected, Elapsed);
    if RS <> nil then
    begin
      PkEntries := nil;
      PkCnt := 0;
      for I := 0 to RS.RowCount - 1 do
      begin
        PkOrd := StrToIntDef(RS.GetString(I, 5), 0);
        if PkOrd > 0 then
        begin
          SetLength(PkEntries, PkCnt + 1);
          PkEntries[PkCnt].OrdPos  := PkOrd;
          PkEntries[PkCnt].ColName := RS.GetString(I, 1);
          Inc(PkCnt);
        end;
      end;

      // Insertion sort berdasarkan ordinal PK (komposit PK biasanya <= 4 kolom)
      for J := 1 to PkCnt - 1 do
      begin
        TmpPk := PkEntries[J];
        K := J - 1;
        while (K >= 0) and (PkEntries[K].OrdPos > TmpPk.OrdPos) do
        begin
          PkEntries[K + 1] := PkEntries[K];
          Dec(K);
        end;
        PkEntries[K + 1] := TmpPk;
      end;

      PkList := '';
      for J := 0 to PkCnt - 1 do
      begin
        if J > 0 then
          PkList := PkList + ', ';
        PkList := PkList + PkEntries[J].ColName;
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
type
  TPkEntry = record
    OrdPos: Integer;
    ColName: string;
  end;
var
  EffSchema, Sql, CreateSqlUpper, PkColsStr, IdxName, IdxOrigin: string;
  RS, RSIdxInfo: IDbResultSet;
  Affected, I, J, N, IdxCount: Int64;
  Elapsed: Double;
  HasAutoIncKeyword: Boolean;
  CurFkId, LastFkId, FkCount, FkColCount: Integer;
  PkEntries: array of TPkEntry;
  PkCnt, K, PkOrd: Integer;
  TmpPk: TPkEntry;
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
    PkEntries := nil;
    PkCnt := 0;

    for I := 0 to N - 1 do
    begin
      Result.Columns[I] := Default(TColumnMeta);
      Result.Columns[I].Name         := RS.GetString(I, 1);
      Result.Columns[I].RawTypeName  := Trim(RS.GetString(I, 2));
      Result.Columns[I].FieldType    := NormalizeFieldType(Result.Columns[I].RawTypeName);
      Result.Columns[I].IsNullable   := StrToIntDef(RS.GetString(I, 3), 0) = 0;
      if not RS.IsNull(I, 4) then
        Result.Columns[I].DefaultValue := RS.GetString(I, 4);

      PkOrd := StrToIntDef(RS.GetString(I, 5), 0);
      Result.Columns[I].IsPrimaryKey := PkOrd > 0;
      Result.Columns[I].IsAutoIncrement :=
        HasAutoIncKeyword and
        Result.Columns[I].IsPrimaryKey and
        SameText(Result.Columns[I].RawTypeName, 'INTEGER');

      if PkOrd > 0 then
      begin
        SetLength(PkEntries, PkCnt + 1);
        PkEntries[PkCnt].OrdPos  := PkOrd;
        PkEntries[PkCnt].ColName := Result.Columns[I].Name;
        Inc(PkCnt);
      end;
    end;

    // Urutkan kolom PK sesuai ordinal komposit PK
    for K := 1 to PkCnt - 1 do
    begin
      TmpPk := PkEntries[K];
      J := K - 1;
      while (J >= 0) and (PkEntries[J].OrdPos > TmpPk.OrdPos) do
      begin
        PkEntries[J + 1] := PkEntries[J];
        Dec(J);
      end;
      PkEntries[J + 1] := TmpPk;
    end;

    PkColsStr := '';
    for K := 0 to PkCnt - 1 do
    begin
      if K > 0 then
        PkColsStr := PkColsStr + ', ';
      PkColsStr := PkColsStr + PkEntries[K].ColName;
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

      // Abaikan autoindex internal PK/UNIQUE agar Visual Table Designer tetap bersih
      if IsInternalAutoIndex(IdxName) then
        Continue;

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

function TSqliteDialect.GenerateCreateTableCore(const ATableDef: TTableDef): string;
var
  SB: TStringBuilder;
  InlinePkIdx, I, PkCnt: Integer;
  HasInlinePk, FirstItem: Boolean;
  PkCols: TStringArray;
  Fk: TForeignKeyMeta;
  TblRef, ActStr: string;
begin
  HasInlinePk := HasInlineAutoIncPk(ATableDef, InlinePkIdx);
  TblRef := QuoteQualifiedName(ATableDef.Meta.Schema, ATableDef.Meta.Name);

  SB := TStringBuilder.Create(512);
  try
    SB.Append('CREATE TABLE ').Append(TblRef).Append(' (').Append(LineEnding);

    FirstItem := True;
    PkCols := nil;
    PkCnt := 0;

    for I := 0 to High(ATableDef.Columns) do
    begin
      if not FirstItem then
        SB.Append(',').Append(LineEnding);
      FirstItem := False;

      SB.Append('  ').Append(BuildColumnDefinition(ATableDef.Columns[I]));

      if (not HasInlinePk) and ATableDef.Columns[I].IsPrimaryKey then
      begin
        SetLength(PkCols, PkCnt + 1);
        PkCols[PkCnt] := ATableDef.Columns[I].Name;
        Inc(PkCnt);
      end;
    end;

    // Table-level PRIMARY KEY (untuk single non-autoinc atau composite PK)
    if (not HasInlinePk) and (PkCnt > 0) then
    begin
      if not FirstItem then
        SB.Append(',').Append(LineEnding);
      FirstItem := False;
      SB.Append('  PRIMARY KEY (').Append(JoinQuotedIdents(PkCols)).Append(')');
    end;

    // Inline FOREIGN KEY constraints (wajib inline di SQLite)
    for I := 0 to High(ATableDef.ForeignKeys) do
    begin
      Fk := ATableDef.ForeignKeys[I];
      if (Length(Fk.Columns) = 0) or (Trim(Fk.RefTable) = '') then
        Continue;

      if not FirstItem then
        SB.Append(',').Append(LineEnding);
      FirstItem := False;

      SB.Append('  ');
      if Trim(Fk.Name) <> '' then
        SB.Append('CONSTRAINT ').Append(QuoteIdent(Trim(Fk.Name))).Append(' ');

      SB.Append('FOREIGN KEY (').Append(JoinQuotedIdents(Fk.Columns))
        .Append(') REFERENCES ').Append(QuoteIdent(Trim(Fk.RefTable)));

      if Length(Fk.RefColumns) > 0 then
        SB.Append(' (').Append(JoinQuotedIdents(Fk.RefColumns)).Append(')');

      ActStr := UpperCase(Trim(Fk.OnUpdate));
      if (ActStr <> '') and (ActStr <> 'NO ACTION') then
        SB.Append(' ON UPDATE ').Append(ActStr);

      ActStr := UpperCase(Trim(Fk.OnDelete));
      if (ActStr <> '') and (ActStr <> 'NO ACTION') then
        SB.Append(' ON DELETE ').Append(ActStr);
    end;

    SB.Append(LineEnding).Append(');');
    Result := SB.ToString;
  finally
    SB.Free;
  end;
end;

function TSqliteDialect.BuildCreateIndexDDL(const ASchema, ATable: string;
  const AIdx: TIndexMeta): string;
var
  IdxRef: string;
begin
  Result := '';
  if AIdx.IsPrimary or IsInternalAutoIndex(AIdx.Name) or
     (Trim(AIdx.Name) = '') or (Length(AIdx.Columns) = 0) then
    Exit;

  IdxRef := QuoteQualifiedName(ASchema, Trim(AIdx.Name));
  if AIdx.IsUnique then
    Result := 'CREATE UNIQUE INDEX IF NOT EXISTS '
  else
    Result := 'CREATE INDEX IF NOT EXISTS ';

  Result := Result + IdxRef + ' ON ' + QuoteIdent(Trim(ATable)) +
    ' (' + JoinQuotedIdents(AIdx.Columns) + ');';
end;

function TSqliteDialect.BuildDropIndexDDL(const ASchema, AIndexName: string): string;
begin
  if Trim(AIndexName) = '' then
    Exit('');
  Result := 'DROP INDEX IF EXISTS ' + QuoteQualifiedName(ASchema, Trim(AIndexName)) + ';';
end;

function TSqliteDialect.BuildDropTableDDL(const ASchema, ATable: string;
  AIfExists: Boolean): string;
begin
  if Trim(ATable) = '' then
    Exit('');
  if AIfExists then
    Result := 'DROP TABLE IF EXISTS ' + QuoteQualifiedName(ASchema, Trim(ATable)) + ';'
  else
    Result := 'DROP TABLE ' + QuoteQualifiedName(ASchema, Trim(ATable)) + ';';
end;

function TSqliteDialect.GenerateCreateTableDDL(const ATableDef: TTableDef): string;
var
  SB: TStringBuilder;
  I: Integer;
  IdxSql: string;
begin
  SB := TStringBuilder.Create(640);
  try
    SB.Append(GenerateCreateTableCore(ATableDef));

    for I := 0 to High(ATableDef.Indexes) do
    begin
      IdxSql := BuildCreateIndexDDL(
        ATableDef.Meta.Schema, ATableDef.Meta.Name, ATableDef.Indexes[I]
      );
      if IdxSql <> '' then
        SB.Append(LineEnding).Append(IdxSql);
    end;

    Result := SB.ToString;
  finally
    SB.Free;
  end;
end;

function TSqliteDialect.BuildTableRebuildDDL(const AOldDef,
  ANewDef: TTableDef): string;
var
  EffSchema, OldRef, TmpName, TmpRef, CommonCols, IdxSql: string;
  TmpDef: TTableDef;
  SB: TStringBuilder;
  I: Integer;
begin
  EffSchema := Trim(ANewDef.Meta.Schema);
  if EffSchema = '' then
    EffSchema := Trim(AOldDef.Meta.Schema);
  if EffSchema = '' then
    EffSchema := 'main';

  OldRef  := QuoteQualifiedName(EffSchema, AOldDef.Meta.Name);
  TmpName := '__admiral_tmp_' + Trim(ANewDef.Meta.Name);
  TmpRef  := QuoteQualifiedName(EffSchema, TmpName);

  TmpDef := ANewDef;
  TmpDef.Meta.Schema := EffSchema;
  TmpDef.Meta.Name   := TmpName;
  TmpDef.Indexes     := nil;

  CommonCols := '';
  for I := 0 to High(ANewDef.Columns) do
  begin
    if FindColumnByName(AOldDef.Columns, ANewDef.Columns[I].Name) >= 0 then
    begin
      if CommonCols <> '' then
        CommonCols := CommonCols + ', ';
      CommonCols := CommonCols + QuoteIdent(ANewDef.Columns[I].Name);
    end;
  end;

  SB := TStringBuilder.Create(1024);
  try
    SB.Append('PRAGMA foreign_keys = OFF;').Append(LineEnding);
    SB.Append('BEGIN TRANSACTION;').Append(LineEnding);
    SB.Append(GenerateCreateTableCore(TmpDef)).Append(LineEnding);

    if CommonCols <> '' then
    begin
      SB.Append('INSERT INTO ').Append(TmpRef)
        .Append(' (').Append(CommonCols).Append(')')
        .Append(LineEnding)
        .Append('SELECT ').Append(CommonCols)
        .Append(' FROM ').Append(OldRef).Append(';').Append(LineEnding);
    end;

    SB.Append('DROP TABLE ').Append(OldRef).Append(';').Append(LineEnding);
    SB.Append('ALTER TABLE ').Append(TmpRef)
      .Append(' RENAME TO ').Append(QuoteIdent(Trim(ANewDef.Meta.Name)))
      .Append(';').Append(LineEnding);

    for I := 0 to High(ANewDef.Indexes) do
    begin
      IdxSql := BuildCreateIndexDDL(EffSchema, ANewDef.Meta.Name, ANewDef.Indexes[I]);
      if IdxSql <> '' then
        SB.Append(IdxSql).Append(LineEnding);
    end;

    SB.Append('COMMIT;').Append(LineEnding);
    SB.Append('PRAGMA foreign_keys = ON;');
    Result := SB.ToString;
  finally
    SB.Free;
  end;
end;

function TSqliteDialect.BuildAlterTableScript(const AOldDef,
  ANewDef: TTableDef): string;
var
  EffSchema, CurTableName, TblRef, IdxSql: string;
  NeedsRebuild: Boolean;
  I, MatchIdx: Integer;
  SB: TStringBuilder;
begin
  Result := '';
  EffSchema := Trim(ANewDef.Meta.Schema);
  if EffSchema = '' then
    EffSchema := Trim(AOldDef.Meta.Schema);
  if EffSchema = '' then
    EffSchema := 'main';

  // Periksa apakah perubahan memerlukan table rebuild penuh di SQLite
  NeedsRebuild := not ForeignKeysEqual(AOldDef.ForeignKeys, ANewDef.ForeignKeys);

  if not NeedsRebuild then
  begin
    // Cek kolom yang dimodifikasi atau kolom baru yang tidak kompatibel dengan ADD COLUMN
    for I := 0 to High(ANewDef.Columns) do
    begin
      MatchIdx := FindColumnByName(AOldDef.Columns, ANewDef.Columns[I].Name);
      if MatchIdx >= 0 then
      begin
        if not ColumnsMetaEqual(AOldDef.Columns[MatchIdx], ANewDef.Columns[I]) then
        begin
          NeedsRebuild := True;
          Break;
        end;
      end
      else
      begin
        // SQLite ADD COLUMN tidak mengizinkan PRIMARY KEY atau NOT NULL tanpa DEFAULT
        if ANewDef.Columns[I].IsPrimaryKey or
           ((not ANewDef.Columns[I].IsNullable) and (Trim(ANewDef.Columns[I].DefaultValue) = '')) then
        begin
          NeedsRebuild := True;
          Break;
        end;
      end;
    end;
  end;

  if not NeedsRebuild then
  begin
    // SQLite tidak mengizinkan DROP COLUMN terhadap kolom Primary Key
    for I := 0 to High(AOldDef.Columns) do
    begin
      if (FindColumnByName(ANewDef.Columns, AOldDef.Columns[I].Name) < 0) and
         AOldDef.Columns[I].IsPrimaryKey then
      begin
        NeedsRebuild := True;
        Break;
      end;
    end;
  end;

  if NeedsRebuild then
    Exit(BuildTableRebuildDDL(AOldDef, ANewDef));

  SB := TStringBuilder.Create(512);
  try
    CurTableName := Trim(AOldDef.Meta.Name);

    // 1. Rename tabel bila nama berubah
    if not SameText(CurTableName, Trim(ANewDef.Meta.Name)) then
    begin
      SB.Append('ALTER TABLE ')
        .Append(QuoteQualifiedName(EffSchema, CurTableName))
        .Append(' RENAME TO ')
        .Append(QuoteIdent(Trim(ANewDef.Meta.Name)))
        .Append(';').Append(LineEnding);
      CurTableName := Trim(ANewDef.Meta.Name);
    end;

    TblRef := QuoteQualifiedName(EffSchema, CurTableName);

    // 2. Hapus indeks lama yang dibuang atau berubah definisinya
    for I := 0 to High(AOldDef.Indexes) do
    begin
      if AOldDef.Indexes[I].IsPrimary or IsInternalAutoIndex(AOldDef.Indexes[I].Name) then
        Continue;
      MatchIdx := FindIndexByName(ANewDef.Indexes, AOldDef.Indexes[I].Name);
      if (MatchIdx < 0) or (not IndexesMetaEqual(AOldDef.Indexes[I], ANewDef.Indexes[MatchIdx])) then
        SB.Append(BuildDropIndexDDL(EffSchema, AOldDef.Indexes[I].Name)).Append(LineEnding);
    end;

    // 3. Hapus kolom yang dibuang (SQLite 3.35+)
    for I := 0 to High(AOldDef.Columns) do
    begin
      if FindColumnByName(ANewDef.Columns, AOldDef.Columns[I].Name) < 0 then
        SB.Append('ALTER TABLE ').Append(TblRef)
          .Append(' DROP COLUMN ').Append(QuoteIdent(AOldDef.Columns[I].Name))
          .Append(';').Append(LineEnding);
    end;

    // 4. Tambah kolom baru
    for I := 0 to High(ANewDef.Columns) do
    begin
      if FindColumnByName(AOldDef.Columns, ANewDef.Columns[I].Name) < 0 then
        SB.Append('ALTER TABLE ').Append(TblRef)
          .Append(' ADD COLUMN ').Append(BuildColumnDefinition(ANewDef.Columns[I]))
          .Append(';').Append(LineEnding);
    end;

    // 5. Buat indeks baru atau yang diperbarui
    for I := 0 to High(ANewDef.Indexes) do
    begin
      if ANewDef.Indexes[I].IsPrimary or IsInternalAutoIndex(ANewDef.Indexes[I].Name) then
        Continue;
      MatchIdx := FindIndexByName(AOldDef.Indexes, ANewDef.Indexes[I].Name);
      if (MatchIdx < 0) or (not IndexesMetaEqual(AOldDef.Indexes[MatchIdx], ANewDef.Indexes[I])) then
      begin
        IdxSql := BuildCreateIndexDDL(EffSchema, CurTableName, ANewDef.Indexes[I]);
        if IdxSql <> '' then
          SB.Append(IdxSql).Append(LineEnding);
      end;
    end;

    Result := Trim(SB.ToString);
  finally
    SB.Free;
  end;
end;

end.
