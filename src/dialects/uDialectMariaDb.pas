unit uDialectMariaDb;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, uDbTypes, uDbInterfaces, uDialectMysql;

type
  // =========================================================================
  // DIALEK MARIADB (PURE FPC, ZERO LCL)
  // Mewarisi TMysqlDialect dengan dukungan fitur spesifik MariaDB:
  // idempotent ALTER DDL (IF [NOT] EXISTS), Visual Table Designer diff,
  // dan inspeksi SEQUENCE (MariaDB 10.3+)
  // =========================================================================
  TMariaDbDialect = class(TMysqlDialect)
  private
    function JoinQuotedIdents(const AIdents: TStringArray): string;
    function BuildMariaFkClause(const AFk: TForeignKeyMeta): string;
    class function ExtractPkColumns(const ACols: TColumnMetaArray): TStringArray;
    class function StringArraysEqual(const A, B: TStringArray): Boolean;
    class function IndexesMetaEqual(const A, B: TIndexMeta): Boolean;
    class function ForeignKeyEqual(const A, B: TForeignKeyMeta): Boolean;
    class function FindIndexByName(const AIndexes: TIndexMetaArray;
      const AName: string): Integer;
    class function FindForeignKeyByName(const AFks: TForeignKeyMetaArray;
      const AName: string): Integer;
  public
    constructor Create;

    function GetEngineType: TDbEngineType; override;

    // Fitur spesifik MariaDB 10.3+: daftar objek SEQUENCE pada skema aktif
    function ListSequences(const AConn: IDbConnection;
      const ASchema: string): TStringArray;

    // Utilitas DDL idempoten khas MariaDB untuk Visual Table Designer
    function BuildCreateIndexDDL(const ASchema, ATable: string;
      const AIdx: TIndexMeta): string; reintroduce;
    function BuildDropIndexDDL(const ASchema, ATable,
      AIndexName: string): string; reintroduce;
    function BuildAddForeignKeyDDL(const ASchema, ATable: string;
      const AFk: TForeignKeyMeta): string; reintroduce;
    function BuildDropForeignKeyDDL(const ASchema, ATable,
      AFkName: string): string; reintroduce;

    // Override ALTER DDL memanfaatkan klausa IF [NOT] EXISTS bawaan MariaDB
    function GenerateAlterTableDDL(const AOldDef,
      ANewDef: TTableDef): TStringArray; override;

    // Skrip ALTER TABLE gabungan untuk pratinjau Visual Table Designer
    function BuildAlterTableScript(const AOldDef,
      ANewDef: TTableDef): string; reintroduce;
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

function TMariaDbDialect.JoinQuotedIdents(const AIdents: TStringArray): string;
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

function TMariaDbDialect.BuildMariaFkClause(const AFk: TForeignKeyMeta): string;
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

  Result := Result + 'FOREIGN KEY IF NOT EXISTS (' + JoinQuotedIdents(AFk.Columns) +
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

class function TMariaDbDialect.ExtractPkColumns(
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

class function TMariaDbDialect.StringArraysEqual(const A, B: TStringArray): Boolean;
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

class function TMariaDbDialect.IndexesMetaEqual(const A, B: TIndexMeta): Boolean;
begin
  Result :=
    SameText(Trim(A.Name), Trim(B.Name)) and
    (A.IsUnique = B.IsUnique) and
    (A.IsPrimary = B.IsPrimary) and
    SameText(Trim(A.IndexType), Trim(B.IndexType)) and
    StringArraysEqual(A.Columns, B.Columns);
end;

class function TMariaDbDialect.ForeignKeyEqual(const A, B: TForeignKeyMeta): Boolean;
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

class function TMariaDbDialect.FindIndexByName(const AIndexes: TIndexMetaArray;
  const AName: string): Integer;
var
  I: Integer;
begin
  for I := 0 to High(AIndexes) do
    if SameText(Trim(AIndexes[I].Name), Trim(AName)) then
      Exit(I);
  Result := -1;
end;

class function TMariaDbDialect.FindForeignKeyByName(
  const AFks: TForeignKeyMetaArray; const AName: string): Integer;
var
  I: Integer;
begin
  for I := 0 to High(AFks) do
    if SameText(Trim(AFks[I].Name), Trim(AName)) then
      Exit(I);
  Result := -1;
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

function TMariaDbDialect.BuildCreateIndexDDL(const ASchema, ATable: string;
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
    Result := 'ALTER TABLE ' + TblRef + ' ADD UNIQUE INDEX IF NOT EXISTS '
  else
    Result := 'ALTER TABLE ' + TblRef + ' ADD INDEX IF NOT EXISTS ';

  Result := Result + QuoteIdent(Trim(AIdx.Name)) +
    ' (' + JoinQuotedIdents(AIdx.Columns) + ')';

  IdxType := UpperCase(Trim(AIdx.IndexType));
  if (IdxType <> '') and (IdxType <> 'BTREE') then
    Result := Result + ' USING ' + IdxType;

  Result := Result + ';';
end;

function TMariaDbDialect.BuildDropIndexDDL(const ASchema, ATable,
  AIndexName: string): string;
begin
  if (Trim(ATable) = '') or (Trim(AIndexName) = '') then
    Exit('');
  Result := 'ALTER TABLE ' + QuoteQualifiedName(ASchema, ATable) +
    ' DROP INDEX IF EXISTS ' + QuoteIdent(Trim(AIndexName)) + ';';
end;

function TMariaDbDialect.BuildAddForeignKeyDDL(const ASchema, ATable: string;
  const AFk: TForeignKeyMeta): string;
var
  FkClause: string;
begin
  FkClause := BuildMariaFkClause(AFk);
  if (Trim(ATable) = '') or (FkClause = '') then
    Exit('');
  Result := 'ALTER TABLE ' + QuoteQualifiedName(ASchema, ATable) +
    ' ADD ' + FkClause + ';';
end;

function TMariaDbDialect.BuildDropForeignKeyDDL(const ASchema, ATable,
  AFkName: string): string;
begin
  if (Trim(ATable) = '') or (Trim(AFkName) = '') then
    Exit('');
  Result := 'ALTER TABLE ' + QuoteQualifiedName(ASchema, ATable) +
    ' DROP FOREIGN KEY IF EXISTS ' + QuoteIdent(Trim(AFkName)) + ';';
end;

function TMariaDbDialect.GenerateAlterTableDDL(const AOldDef,
  ANewDef: TTableDef): TStringArray;
var
  EffSchema, CurTable, TableRef, AlterClause, OptClause: string;
  OldPk, NewPk: TStringArray;
  PkChanged: Boolean;
  I, MatchIdx, Count: Integer;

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

  EffSchema := Trim(ANewDef.Meta.Schema);
  if EffSchema = '' then
    EffSchema := Trim(AOldDef.Meta.Schema);

  CurTable := Trim(AOldDef.Meta.Name);
  OldPk := ExtractPkColumns(AOldDef.Columns);
  NewPk := ExtractPkColumns(ANewDef.Columns);
  PkChanged := not StringArraysEqual(OldPk, NewPk);

  // 1. Rename tabel jika nama berubah
  if (CurTable <> '') and (not SameText(CurTable, Trim(ANewDef.Meta.Name))) then
  begin
    PushStmt(Format('ALTER TABLE %s RENAME TO %s;', [
      QuoteQualifiedName(EffSchema, CurTable),
      QuoteIdent(Trim(ANewDef.Meta.Name))
    ]));
    CurTable := Trim(ANewDef.Meta.Name);
  end;

  TableRef := QuoteQualifiedName(EffSchema, CurTable);

  // 2. Hapus Foreign Key yang dibuang atau berubah (idempoten)
  for I := 0 to High(AOldDef.ForeignKeys) do
  begin
    MatchIdx := FindForeignKeyByName(ANewDef.ForeignKeys, AOldDef.ForeignKeys[I].Name);
    if (MatchIdx < 0) or (not ForeignKeyEqual(AOldDef.ForeignKeys[I], ANewDef.ForeignKeys[MatchIdx])) then
      PushStmt(BuildDropForeignKeyDDL(EffSchema, CurTable, AOldDef.ForeignKeys[I].Name));
  end;

  // 3. Hapus Indeks non-PK yang dibuang atau berubah (idempoten)
  for I := 0 to High(AOldDef.Indexes) do
  begin
    if AOldDef.Indexes[I].IsPrimary or SameText(Trim(AOldDef.Indexes[I].Name), 'PRIMARY') then
      Continue;
    MatchIdx := FindIndexByName(ANewDef.Indexes, AOldDef.Indexes[I].Name);
    if (MatchIdx < 0) or (not IndexesMetaEqual(AOldDef.Indexes[I], ANewDef.Indexes[MatchIdx])) then
      PushStmt(BuildDropIndexDDL(EffSchema, CurTable, AOldDef.Indexes[I].Name));
  end;

  // 4. Hapus Primary Key lama bila susunan PK berubah
  if PkChanged and (Length(OldPk) > 0) then
    PushStmt(Format('ALTER TABLE %s DROP PRIMARY KEY;', [TableRef]));

  // 5. Penghapusan kolom (aman dengan IF EXISTS khas MariaDB)
  for I := 0 to High(AOldDef.Columns) do
  begin
    if FindColumnIndex(ANewDef.Columns, AOldDef.Columns[I].Name) < 0 then
      PushStmt(Format('ALTER TABLE %s DROP COLUMN IF EXISTS %s;', [
        TableRef, QuoteIdent(Trim(AOldDef.Columns[I].Name))
      ]));
  end;

  // 6. Penambahan & modifikasi kolom (aman dengan IF NOT EXISTS khas MariaDB)
  for I := 0 to High(ANewDef.Columns) do
  begin
    MatchIdx := FindColumnIndex(AOldDef.Columns, ANewDef.Columns[I].Name);
    if MatchIdx < 0 then
      PushStmt(Format('ALTER TABLE %s ADD COLUMN IF NOT EXISTS %s;', [
        TableRef, BuildColumnDefinition(ANewDef.Columns[I])
      ]))
    else if (not ColumnSignatureEquals(AOldDef.Columns[MatchIdx], ANewDef.Columns[I])) or
            (Trim(AOldDef.Columns[MatchIdx].Comment) <> Trim(ANewDef.Columns[I].Comment)) then
    begin
      AlterClause := BuildAlterColumnClause(AOldDef.Columns[MatchIdx], ANewDef.Columns[I]);
      if AlterClause <> '' then
        PushStmt(Format('ALTER TABLE %s %s;', [TableRef, AlterClause]));
    end;
  end;

  // 7. Buat Primary Key baru bila susunan PK berubah
  if PkChanged and (Length(NewPk) > 0) then
    PushStmt(Format('ALTER TABLE %s ADD PRIMARY KEY (%s);', [
      TableRef, JoinQuotedIdents(NewPk)
    ]));

  // 8. Tambah Indeks baru atau yang diperbarui (idempoten)
  for I := 0 to High(ANewDef.Indexes) do
  begin
    if ANewDef.Indexes[I].IsPrimary or SameText(Trim(ANewDef.Indexes[I].Name), 'PRIMARY') then
      Continue;
    MatchIdx := FindIndexByName(AOldDef.Indexes, ANewDef.Indexes[I].Name);
    if (MatchIdx < 0) or (not IndexesMetaEqual(AOldDef.Indexes[MatchIdx], ANewDef.Indexes[I])) then
      PushStmt(BuildCreateIndexDDL(EffSchema, CurTable, ANewDef.Indexes[I]));
  end;

  // 9. Tambah Foreign Key baru atau yang diperbarui (idempoten)
  for I := 0 to High(ANewDef.ForeignKeys) do
  begin
    MatchIdx := FindForeignKeyByName(AOldDef.ForeignKeys, ANewDef.ForeignKeys[I].Name);
    if (MatchIdx < 0) or (not ForeignKeyEqual(AOldDef.ForeignKeys[MatchIdx], ANewDef.ForeignKeys[I])) then
      PushStmt(BuildAddForeignKeyDDL(EffSchema, CurTable, ANewDef.ForeignKeys[I]));
  end;

  // 10. Perbarui opsi tabel (ENGINE / COMMENT) jika berubah
  OptClause := '';
  if (Trim(ANewDef.Meta.Engine) <> '') and
     (not SameText(Trim(AOldDef.Meta.Engine), Trim(ANewDef.Meta.Engine))) then
    OptClause := OptClause + ' ENGINE=' + Trim(ANewDef.Meta.Engine);

  if Trim(AOldDef.Meta.Comment) <> Trim(ANewDef.Meta.Comment) then
    OptClause := OptClause + ' COMMENT=' + EscapeLiteral(ANewDef.Meta.Comment);

  if OptClause <> '' then
    PushStmt(Format('ALTER TABLE %s%s;', [TableRef, OptClause]));
end;

function TMariaDbDialect.BuildAlterTableScript(const AOldDef,
  ANewDef: TTableDef): string;
var
  Stmts: TStringArray;
  SB: TStringBuilder;
  I: Integer;
begin
  Stmts := GenerateAlterTableDDL(AOldDef, ANewDef);
  if Length(Stmts) = 0 then
    Exit('');

  SB := TStringBuilder.Create(512);
  try
    for I := 0 to High(Stmts) do
    begin
      if I > 0 then
        SB.Append(LineEnding);
      SB.Append(Stmts[I]);
    end;
    Result := SB.ToString;
  finally
    SB.Free;
  end;
end;

end.
