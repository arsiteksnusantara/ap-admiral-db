unit uDlgTableDesigner;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, Dialogs, ComCtrls, StdCtrls,
  ExtCtrls, Grids, Clipbrd,
  uDbTypes, uDbInterfaces, uDrvFactory, uSqlTokenizer,
  uDialectSqlite, uDialectMysql, uDialectMariaDb, uDialectPostgres,
  uSafetyGuard, uDlgProdConfirm, uAudioManager, uWin32LightStyle;

type
  TTableDesignerMode = (tdmCreate, tdmAlter);

  // =========================================================================
  // VISUAL TABLE DESIGNER (CREATE / ALTER TABLE + INDEX + FK + DDL PREVIEW)
  // Terintegrasi dengan TSafetyGuard & TDlgProdConfirm untuk proteksi PROD
  // =========================================================================
  TDlgTableDesigner = class(TForm)
    btnAddCol: TButton;
    btnAddFk: TButton;
    btnAddIdx: TButton;
    btnApply: TButton;
    btnCancel: TButton;
    btnColDown: TButton;
    btnColUp: TButton;
    btnCopyDdl: TButton;
    btnDelCol: TButton;
    btnDelFk: TButton;
    btnDelIdx: TButton;
    btnPreviewSql: TButton;
    btnRefreshDdl: TButton;
    cbEngine: TComboBox;
    edtComment: TEdit;
    edtSchema: TEdit;
    edtTableName: TEdit;
    lblComment: TLabel;
    lblEngine: TLabel;
    lblEngineBadge: TLabel;
    lblSchema: TLabel;
    lblStatus: TLabel;
    lblTableName: TLabel;
    lblTitle: TLabel;
    memDdl: TMemo;
    pcDesigner: TPageControl;
    pnlColTools: TPanel;
    pnlDdlTools: TPanel;
    pnlFkTools: TPanel;
    pnlFooter: TPanel;
    pnlHeader: TPanel;
    pnlIdxTools: TPanel;
    sgColumns: TStringGrid;
    sgFks: TStringGrid;
    sgIndexes: TStringGrid;
    tsColumns: TTabSheet;
    tsDdlPreview: TTabSheet;
    tsForeignKeys: TTabSheet;
    tsIndexes: TTabSheet;
    procedure btnAddColClick(Sender: TObject);
    procedure btnAddFkClick(Sender: TObject);
    procedure btnAddIdxClick(Sender: TObject);
    procedure btnApplyClick(Sender: TObject);
    procedure btnColDownClick(Sender: TObject);
    procedure btnColUpClick(Sender: TObject);
    procedure btnCopyDdlClick(Sender: TObject);
    procedure btnDelColClick(Sender: TObject);
    procedure btnDelFkClick(Sender: TObject);
    procedure btnDelIdxClick(Sender: TObject);
    procedure btnPreviewSqlClick(Sender: TObject);
    procedure btnRefreshDdlClick(Sender: TObject);
    procedure FormCreate(Sender: TObject);
    procedure FormShow(Sender: TObject);
    procedure pcDesignerChange(Sender: TObject);
  private
    FConn: IDbConnection;
    FMode: TTableDesignerMode;
    FSchema: string;
    FOldDef: TTableDef;
    FLastAppliedTable: string;

    procedure InitGrids;
    procedure ConfigureEngineControls;
    procedure LoadTableDefToUI(const ADef: TTableDef);
    procedure AddDefaultIdColumn;
    function CollectTableDefFromUI: TTableDef;
    function GenerateDdlSql: string;
    function ValidateDesign(out AErrMsg: string): Boolean;
    procedure RefreshDdlPreview;
    procedure SwapGridRows(AGrid: TStringGrid; ARowA, ARowB: Integer);
    procedure DeleteGridRow(AGrid: TStringGrid; ARow: Integer);

    class function SplitCsvIdents(const AText: string): TStringArray;
    class function JoinCsvIdents(const AArr: TStringArray): string;
  public
    class function ExecuteCreate(AOwner: TComponent; const AConn: IDbConnection;
      const ASchema: string; out ACreatedTable: string): Boolean;

    class function ExecuteAlter(AOwner: TComponent; const AConn: IDbConnection;
      const ASchema, ATable: string; out AFinalTable: string): Boolean;
  end;

implementation

{$R *.lfm}

{ TDlgTableDesigner }

procedure TDlgTableDesigner.FormCreate(Sender: TObject);
begin
  FConn := nil;
  FMode := tdmCreate;
  FSchema := '';
  FOldDef := Default(TTableDef);
  FLastAppliedTable := '';
  InitGrids;
end;

procedure TDlgTableDesigner.FormShow(Sender: TObject);
begin
  LightStyle.ApplyWindowChrome(Handle);
  if edtTableName.CanFocus then
    edtTableName.SetFocus;
end;

class function TDlgTableDesigner.SplitCsvIdents(const AText: string): TStringArray;
var
  SL: TStringList;
  I, Cnt: Integer;
  Item: string;
begin
  Result := nil;
  if Trim(AText) = '' then
    Exit;

  SL := TStringList.Create;
  try
    SL.Delimiter := ',';
    SL.StrictDelimiter := True;
    SL.DelimitedText := AText;
    Cnt := 0;
    for I := 0 to SL.Count - 1 do
    begin
      Item := Trim(SL[I]);
      if Item <> '' then
      begin
        SetLength(Result, Cnt + 1);
        Result[Cnt] := Item;
        Inc(Cnt);
      end;
    end;
  finally
    SL.Free;
  end;
end;

class function TDlgTableDesigner.JoinCsvIdents(const AArr: TStringArray): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(AArr) do
  begin
    if I > 0 then
      Result := Result + ', ';
    Result := Result + Trim(AArr[I]);
  end;
end;

procedure TDlgTableDesigner.InitGrids;
var
  Col: TGridColumn;
begin
  // 1. Grid Kolom
  sgColumns.Columns.Clear;

  Col := sgColumns.Columns.Add;
  Col.Title.Caption := 'Nama Kolom';
  Col.Width := 160;

  Col := sgColumns.Columns.Add;
  Col.Title.Caption := 'Tipe Data';
  Col.Width := 145;
  Col.ButtonStyle := cbsPickList;

  Col := sgColumns.Columns.Add;
  Col.Title.Caption := 'PK';
  Col.Width := 44;
  Col.Alignment := taCenter;
  Col.ButtonStyle := cbsCheckboxColumn;
  Col.ValueChecked := '1';
  Col.ValueUnchecked := '0';

  Col := sgColumns.Columns.Add;
  Col.Title.Caption := 'NOT NULL';
  Col.Width := 74;
  Col.Alignment := taCenter;
  Col.ButtonStyle := cbsCheckboxColumn;
  Col.ValueChecked := '1';
  Col.ValueUnchecked := '0';

  Col := sgColumns.Columns.Add;
  Col.Title.Caption := 'AUTO INC';
  Col.Width := 74;
  Col.Alignment := taCenter;
  Col.ButtonStyle := cbsCheckboxColumn;
  Col.ValueChecked := '1';
  Col.ValueUnchecked := '0';

  Col := sgColumns.Columns.Add;
  Col.Title.Caption := 'Default';
  Col.Width := 135;

  Col := sgColumns.Columns.Add;
  Col.Title.Caption := 'Komentar';
  Col.Width := 180;

  // 2. Grid Indeks
  sgIndexes.Columns.Clear;

  Col := sgIndexes.Columns.Add;
  Col.Title.Caption := 'Nama Indeks';
  Col.Width := 210;

  Col := sgIndexes.Columns.Add;
  Col.Title.Caption := 'Kolom (pisahkan koma)';
  Col.Width := 320;

  Col := sgIndexes.Columns.Add;
  Col.Title.Caption := 'UNIQUE';
  Col.Width := 72;
  Col.Alignment := taCenter;
  Col.ButtonStyle := cbsCheckboxColumn;
  Col.ValueChecked := '1';
  Col.ValueUnchecked := '0';

  Col := sgIndexes.Columns.Add;
  Col.Title.Caption := 'Tipe';
  Col.Width := 110;
  Col.ButtonStyle := cbsPickList;
  Col.PickList.AddStrings(['BTREE', 'HASH', 'GIN', 'GIST', 'FULLTEXT']);

  // 3. Grid Foreign Keys
  sgFks.Columns.Clear;

  Col := sgFks.Columns.Add;
  Col.Title.Caption := 'Nama Constraint';
  Col.Width := 155;

  Col := sgFks.Columns.Add;
  Col.Title.Caption := 'Kolom Lokal';
  Col.Width := 130;

  Col := sgFks.Columns.Add;
  Col.Title.Caption := 'Tabel Referensi';
  Col.Width := 145;

  Col := sgFks.Columns.Add;
  Col.Title.Caption := 'Kolom Referensi';
  Col.Width := 130;

  Col := sgFks.Columns.Add;
  Col.Title.Caption := 'ON UPDATE';
  Col.Width := 115;
  Col.ButtonStyle := cbsPickList;
  Col.PickList.AddStrings(['NO ACTION', 'RESTRICT', 'CASCADE', 'SET NULL', 'SET DEFAULT']);

  Col := sgFks.Columns.Add;
  Col.Title.Caption := 'ON DELETE';
  Col.Width := 115;
  Col.ButtonStyle := cbsPickList;
  Col.PickList.AddStrings(['NO ACTION', 'RESTRICT', 'CASCADE', 'SET NULL', 'SET DEFAULT']);
end;

procedure TDlgTableDesigner.ConfigureEngineControls;
var
  Eng: TDbEngineType;
  TypePick: TStrings;
  IsMysqlFamily: Boolean;
begin
  if FConn = nil then
    Exit;

  Eng := FConn.GetEngineType;
  lblEngineBadge.Caption := 'Engine: ' + DbEngineToStr(Eng);

  IsMysqlFamily := Eng in [deMySQL, deMariaDB];
  lblEngine.Visible := IsMysqlFamily;
  cbEngine.Visible  := IsMysqlFamily;

  // SQLite tidak mendukung komentar tabel/kolom pada DDL standar
  lblComment.Visible := Eng <> deSQLite;
  edtComment.Visible := Eng <> deSQLite;

  TypePick := sgColumns.Columns[1].PickList;
  TypePick.Clear;

  case Eng of
    deSQLite:
      TypePick.AddStrings([
        'INTEGER', 'TEXT', 'REAL', 'NUMERIC', 'BLOB', 'VARCHAR(255)', 'DATETIME'
      ]);
    deMySQL, deMariaDB:
      TypePick.AddStrings([
        'INT', 'BIGINT', 'SMALLINT', 'TINYINT(1)',
        'VARCHAR(255)', 'VARCHAR(100)', 'CHAR(36)', 'TEXT', 'LONGTEXT',
        'DECIMAL(18,2)', 'DOUBLE', 'BOOLEAN',
        'DATE', 'DATETIME', 'TIMESTAMP', 'JSON', 'BLOB'
      ]);
    dePostgreSQL:
      TypePick.AddStrings([
        'integer', 'bigint', 'smallint', 'serial', 'bigserial',
        'varchar(255)', 'varchar(100)', 'text', 'uuid',
        'numeric(18,2)', 'double precision', 'boolean',
        'date', 'timestamp', 'timestamptz', 'jsonb', 'bytea'
      ]);
  end;
end;

procedure TDlgTableDesigner.AddDefaultIdColumn;
var
  Eng: TDbEngineType;
  IdType: string;
begin
  if FConn <> nil then
    Eng := FConn.GetEngineType
  else
    Eng := deSQLite;

  case Eng of
    deSQLite:     IdType := 'INTEGER';
    dePostgreSQL: IdType := 'bigint';
  else
    IdType := 'BIGINT';
  end;

  sgColumns.RowCount := 2;
  sgColumns.Cells[0, 1] := 'id';
  sgColumns.Cells[1, 1] := IdType;
  sgColumns.Cells[2, 1] := '1'; // PK
  sgColumns.Cells[3, 1] := '1'; // NOT NULL
  sgColumns.Cells[4, 1] := '1'; // AUTO INC
  sgColumns.Cells[5, 1] := '';
  sgColumns.Cells[6, 1] := '';
end;

procedure TDlgTableDesigner.LoadTableDefToUI(const ADef: TTableDef);
var
  I, RowIdx: Integer;
begin
  edtSchema.Text    := ADef.Meta.Schema;
  edtTableName.Text := ADef.Meta.Name;
  edtComment.Text   := ADef.Meta.Comment;

  if Trim(ADef.Meta.Engine) <> '' then
    cbEngine.Text := ADef.Meta.Engine
  else
    cbEngine.Text := 'InnoDB';

  // 1. Kolom
  sgColumns.RowCount := 1 + Length(ADef.Columns);
  for I := 0 to High(ADef.Columns) do
  begin
    RowIdx := I + 1;
    sgColumns.Cells[0, RowIdx] := ADef.Columns[I].Name;
    sgColumns.Cells[1, RowIdx] := ADef.Columns[I].RawTypeName;
    if ADef.Columns[I].IsPrimaryKey then sgColumns.Cells[2, RowIdx] := '1' else sgColumns.Cells[2, RowIdx] := '0';
    if not ADef.Columns[I].IsNullable then sgColumns.Cells[3, RowIdx] := '1' else sgColumns.Cells[3, RowIdx] := '0';
    if ADef.Columns[I].IsAutoIncrement then sgColumns.Cells[4, RowIdx] := '1' else sgColumns.Cells[4, RowIdx] := '0';
    sgColumns.Cells[5, RowIdx] := ADef.Columns[I].DefaultValue;
    sgColumns.Cells[6, RowIdx] := ADef.Columns[I].Comment;
  end;

  // 2. Indeks (hanya non-PK; PK dikelola lewat checkbox PK pada tab Kolom)
  sgIndexes.RowCount := 1;
  for I := 0 to High(ADef.Indexes) do
  begin
    if ADef.Indexes[I].IsPrimary or SameText(Trim(ADef.Indexes[I].Name), 'PRIMARY') then
      Continue;
    RowIdx := sgIndexes.RowCount;
    sgIndexes.RowCount := RowIdx + 1;
    sgIndexes.Cells[0, RowIdx] := ADef.Indexes[I].Name;
    sgIndexes.Cells[1, RowIdx] := JoinCsvIdents(ADef.Indexes[I].Columns);
    if ADef.Indexes[I].IsUnique then sgIndexes.Cells[2, RowIdx] := '1' else sgIndexes.Cells[2, RowIdx] := '0';
    if Trim(ADef.Indexes[I].IndexType) <> '' then
      sgIndexes.Cells[3, RowIdx] := ADef.Indexes[I].IndexType
    else
      sgIndexes.Cells[3, RowIdx] := 'BTREE';
  end;

  // 3. Foreign Keys
  sgFks.RowCount := 1 + Length(ADef.ForeignKeys);
  for I := 0 to High(ADef.ForeignKeys) do
  begin
    RowIdx := I + 1;
    sgFks.Cells[0, RowIdx] := ADef.ForeignKeys[I].Name;
    sgFks.Cells[1, RowIdx] := JoinCsvIdents(ADef.ForeignKeys[I].Columns);
    sgFks.Cells[2, RowIdx] := ADef.ForeignKeys[I].RefTable;
    sgFks.Cells[3, RowIdx] := JoinCsvIdents(ADef.ForeignKeys[I].RefColumns);
    if Trim(ADef.ForeignKeys[I].OnUpdate) <> '' then
      sgFks.Cells[4, RowIdx] := UpperCase(Trim(ADef.ForeignKeys[I].OnUpdate))
    else
      sgFks.Cells[4, RowIdx] := 'NO ACTION';
    if Trim(ADef.ForeignKeys[I].OnDelete) <> '' then
      sgFks.Cells[5, RowIdx] := UpperCase(Trim(ADef.ForeignKeys[I].OnDelete))
    else
      sgFks.Cells[5, RowIdx] := 'NO ACTION';
  end;
end;

function TDlgTableDesigner.CollectTableDefFromUI: TTableDef;
var
  I, Cnt: Integer;
  ColName, IdxName, FkName, RefTbl: string;
begin
  Result := Default(TTableDef);
  Result.Meta.Schema  := Trim(edtSchema.Text);
  Result.Meta.Name    := Trim(edtTableName.Text);
  Result.Meta.Comment := Trim(edtComment.Text);

  if cbEngine.Visible then
    Result.Meta.Engine := Trim(cbEngine.Text)
  else if FConn <> nil then
    Result.Meta.Engine := DbEngineToStr(FConn.GetEngineType);

  // 1. Kolom
  Cnt := 0;
  for I := 1 to sgColumns.RowCount - 1 do
  begin
    ColName := Trim(sgColumns.Cells[0, I]);
    if ColName = '' then
      Continue;

    SetLength(Result.Columns, Cnt + 1);
    Result.Columns[Cnt] := Default(TColumnMeta);
    Result.Columns[Cnt].Name            := ColName;
    Result.Columns[Cnt].RawTypeName     := Trim(sgColumns.Cells[1, I]);
    Result.Columns[Cnt].IsPrimaryKey    := (sgColumns.Cells[2, I] = '1');
    Result.Columns[Cnt].IsNullable      := (sgColumns.Cells[3, I] <> '1');
    Result.Columns[Cnt].IsAutoIncrement := (sgColumns.Cells[4, I] = '1');
    Result.Columns[Cnt].DefaultValue    := Trim(sgColumns.Cells[5, I]);
    Result.Columns[Cnt].Comment         := Trim(sgColumns.Cells[6, I]);
    Inc(Cnt);
  end;

  // 2. Indeks
  Cnt := 0;
  for I := 1 to sgIndexes.RowCount - 1 do
  begin
    IdxName := Trim(sgIndexes.Cells[0, I]);
    if (IdxName = '') or (Trim(sgIndexes.Cells[1, I]) = '') then
      Continue;

    SetLength(Result.Indexes, Cnt + 1);
    Result.Indexes[Cnt] := Default(TIndexMeta);
    Result.Indexes[Cnt].Name      := IdxName;
    Result.Indexes[Cnt].Columns   := SplitCsvIdents(sgIndexes.Cells[1, I]);
    Result.Indexes[Cnt].IsUnique  := (sgIndexes.Cells[2, I] = '1');
    Result.Indexes[Cnt].IsPrimary := False;
    Result.Indexes[Cnt].IndexType := Trim(sgIndexes.Cells[3, I]);
    Inc(Cnt);
  end;

  // 3. Foreign Keys
  Cnt := 0;
  for I := 1 to sgFks.RowCount - 1 do
  begin
    RefTbl := Trim(sgFks.Cells[2, I]);
    if (RefTbl = '') or (Trim(sgFks.Cells[1, I]) = '') then
      Continue;

    FkName := Trim(sgFks.Cells[0, I]);
    if FkName = '' then
      FkName := Format('fk_%s_%d', [Result.Meta.Name, Cnt + 1]);

    SetLength(Result.ForeignKeys, Cnt + 1);
    Result.ForeignKeys[Cnt] := Default(TForeignKeyMeta);
    Result.ForeignKeys[Cnt].Name       := FkName;
    Result.ForeignKeys[Cnt].Columns    := SplitCsvIdents(sgFks.Cells[1, I]);
    Result.ForeignKeys[Cnt].RefSchema  := Result.Meta.Schema;
    Result.ForeignKeys[Cnt].RefTable   := RefTbl;
    Result.ForeignKeys[Cnt].RefColumns := SplitCsvIdents(sgFks.Cells[3, I]);
    Result.ForeignKeys[Cnt].OnUpdate   := Trim(sgFks.Cells[4, I]);
    Result.ForeignKeys[Cnt].OnDelete   := Trim(sgFks.Cells[5, I]);
    Inc(Cnt);
  end;
end;

function TDlgTableDesigner.GenerateDdlSql: string;
var
  NewDef: TTableDef;
  Dialect: IDbDialect;
  DialectObj: TObject;
  Stmts: TStringArray;
  I: Integer;
begin
  Result := '';
  if FConn = nil then
    Exit;

  NewDef  := CollectTableDefFromUI;
  Dialect := TDbDriverFactory.GetDialect(FConn.GetEngineType);

  if FMode = tdmCreate then
    Result := Dialect.GenerateCreateTableDDL(NewDef)
  else
  begin
    DialectObj := Dialect as TObject;
    if DialectObj is TSqliteDialect then
      Result := TSqliteDialect(DialectObj).BuildAlterTableScript(FOldDef, NewDef)
    else if DialectObj is TMariaDbDialect then
      Result := TMariaDbDialect(DialectObj).BuildAlterTableScript(FOldDef, NewDef)
    else if DialectObj is TMysqlDialect then
      Result := TMysqlDialect(DialectObj).BuildAlterTableScript(FOldDef, NewDef)
    else if DialectObj is TPostgresDialect then
      Result := TPostgresDialect(DialectObj).BuildAlterTableScript(FOldDef, NewDef)
    else
    begin
      Stmts := Dialect.GenerateAlterTableDDL(FOldDef, NewDef);
      for I := 0 to High(Stmts) do
      begin
        if I > 0 then
          Result := Result + LineEnding;
        Result := Result + Stmts[I];
      end;
    end;
  end;
end;

function TDlgTableDesigner.ValidateDesign(out AErrMsg: string): Boolean;
var
  Def: TTableDef;
  I, J: Integer;
begin
  Result := False;
  AErrMsg := '';

  Def := CollectTableDefFromUI;
  if Def.Meta.Name = '' then
  begin
    AErrMsg := 'Nama tabel tidak boleh kosong.';
    Exit;
  end;

  if Length(Def.Columns) = 0 then
  begin
    AErrMsg := 'Tabel harus memiliki minimal satu kolom.';
    Exit;
  end;

  for I := 0 to High(Def.Columns) do
  begin
    if Trim(Def.Columns[I].RawTypeName) = '' then
    begin
      AErrMsg := Format('Tipe data untuk kolom "%s" tidak boleh kosong.', [Def.Columns[I].Name]);
      Exit;
    end;

    for J := I + 1 to High(Def.Columns) do
    begin
      if SameText(Def.Columns[I].Name, Def.Columns[J].Name) then
      begin
        AErrMsg := Format('Nama kolom duplikat terdeteksi: "%s".', [Def.Columns[I].Name]);
        Exit;
      end;
    end;
  end;

  Result := True;
end;

procedure TDlgTableDesigner.RefreshDdlPreview;
var
  Sql: string;
begin
  Sql := Trim(GenerateDdlSql);
  if Sql = '' then
    memDdl.Text := '-- Belum ada perubahan struktur tabel.'
  else
    memDdl.Text := Sql;
end;

procedure TDlgTableDesigner.SwapGridRows(AGrid: TStringGrid; ARowA, ARowB: Integer);
var
  C: Integer;
  Tmp: string;
begin
  if (ARowA < 1) or (ARowB < 1) or
     (ARowA >= AGrid.RowCount) or (ARowB >= AGrid.RowCount) or
     (ARowA = ARowB) then
    Exit;

  for C := 0 to AGrid.ColCount - 1 do
  begin
    Tmp := AGrid.Cells[C, ARowA];
    AGrid.Cells[C, ARowA] := AGrid.Cells[C, ARowB];
    AGrid.Cells[C, ARowB] := Tmp;
  end;
  AGrid.Row := ARowB;
end;

procedure TDlgTableDesigner.DeleteGridRow(AGrid: TStringGrid; ARow: Integer);
var
  R, C: Integer;
begin
  if (ARow < 1) or (ARow >= AGrid.RowCount) then
    Exit;

  for R := ARow to AGrid.RowCount - 2 do
    for C := 0 to AGrid.ColCount - 1 do
      AGrid.Cells[C, R] := AGrid.Cells[C, R + 1];

  AGrid.RowCount := AGrid.RowCount - 1;
end;

procedure TDlgTableDesigner.btnAddColClick(Sender: TObject);
var
  R: Integer;
  DefType: string;
begin
  if (FConn <> nil) and (FConn.GetEngineType = deSQLite) then
    DefType := 'TEXT'
  else if (FConn <> nil) and (FConn.GetEngineType = dePostgreSQL) then
    DefType := 'varchar(255)'
  else
    DefType := 'VARCHAR(255)';

  R := sgColumns.RowCount;
  sgColumns.RowCount := R + 1;
  sgColumns.Cells[0, R] := 'kolom_' + IntToStr(R);
  sgColumns.Cells[1, R] := DefType;
  sgColumns.Cells[2, R] := '0';
  sgColumns.Cells[3, R] := '0';
  sgColumns.Cells[4, R] := '0';
  sgColumns.Cells[5, R] := '';
  sgColumns.Cells[6, R] := '';
  sgColumns.Row := R;
  sgColumns.Col := 0;
  if sgColumns.CanFocus then
    sgColumns.SetFocus;
end;

procedure TDlgTableDesigner.btnDelColClick(Sender: TObject);
begin
  if (sgColumns.Row >= 1) and (sgColumns.RowCount > 1) then
    DeleteGridRow(sgColumns, sgColumns.Row);
end;

procedure TDlgTableDesigner.btnColUpClick(Sender: TObject);
begin
  if sgColumns.Row > 1 then
    SwapGridRows(sgColumns, sgColumns.Row, sgColumns.Row - 1);
end;

procedure TDlgTableDesigner.btnColDownClick(Sender: TObject);
begin
  if (sgColumns.Row >= 1) and (sgColumns.Row < sgColumns.RowCount - 1) then
    SwapGridRows(sgColumns, sgColumns.Row, sgColumns.Row + 1);
end;

procedure TDlgTableDesigner.btnAddIdxClick(Sender: TObject);
var
  R: Integer;
  TblPrefix: string;
begin
  TblPrefix := Trim(edtTableName.Text);
  if TblPrefix = '' then
    TblPrefix := 'tbl';

  R := sgIndexes.RowCount;
  sgIndexes.RowCount := R + 1;
  sgIndexes.Cells[0, R] := Format('idx_%s_%d', [TblPrefix, R]);
  sgIndexes.Cells[1, R] := '';
  sgIndexes.Cells[2, R] := '0';
  sgIndexes.Cells[3, R] := 'BTREE';
  sgIndexes.Row := R;
  sgIndexes.Col := 0;
  if sgIndexes.CanFocus then
    sgIndexes.SetFocus;
end;

procedure TDlgTableDesigner.btnDelIdxClick(Sender: TObject);
begin
  if (sgIndexes.Row >= 1) and (sgIndexes.RowCount > 1) then
    DeleteGridRow(sgIndexes, sgIndexes.Row);
end;

procedure TDlgTableDesigner.btnAddFkClick(Sender: TObject);
var
  R: Integer;
  TblPrefix: string;
begin
  TblPrefix := Trim(edtTableName.Text);
  if TblPrefix = '' then
    TblPrefix := 'tbl';

  R := sgFks.RowCount;
  sgFks.RowCount := R + 1;
  sgFks.Cells[0, R] := Format('fk_%s_%d', [TblPrefix, R]);
  sgFks.Cells[1, R] := '';
  sgFks.Cells[2, R] := '';
  sgFks.Cells[3, R] := 'id';
  sgFks.Cells[4, R] := 'NO ACTION';
  sgFks.Cells[5, R] := 'NO ACTION';
  sgFks.Row := R;
  sgFks.Col := 0;
  if sgFks.CanFocus then
    sgFks.SetFocus;
end;

procedure TDlgTableDesigner.btnDelFkClick(Sender: TObject);
begin
  if (sgFks.Row >= 1) and (sgFks.RowCount > 1) then
    DeleteGridRow(sgFks, sgFks.Row);
end;

procedure TDlgTableDesigner.pcDesignerChange(Sender: TObject);
begin
  if pcDesigner.ActivePage = tsDdlPreview then
    RefreshDdlPreview;
end;

procedure TDlgTableDesigner.btnRefreshDdlClick(Sender: TObject);
begin
  RefreshDdlPreview;
end;

procedure TDlgTableDesigner.btnCopyDdlClick(Sender: TObject);
begin
  RefreshDdlPreview;
  Clipboard.AsText := memDdl.Text;
  lblStatus.Caption := 'DDL disalin ke clipboard.';
end;

procedure TDlgTableDesigner.btnPreviewSqlClick(Sender: TObject);
begin
  RefreshDdlPreview;
  pcDesigner.ActivePage := tsDdlPreview;
end;

procedure TDlgTableDesigner.btnApplyClick(Sender: TObject);
var
  ErrMsg, DdlSql: string;
  Prof: TConnProfile;
  SafetyRes: TSafetyCheckResult;
  Stmts: TStringArray;
  I: Integer;
  Affected: Int64;
  Elapsed: Double;
  PrevCursor: TCursor;
begin
  if (FConn = nil) or (not FConn.IsConnected) then
  begin
    MessageDlg('Koneksi Terputus', 'Koneksi database tidak aktif.', mtError, [mbOK], 0);
    Exit;
  end;

  if not ValidateDesign(ErrMsg) then
  begin
    MessageDlg('Validasi Struktur Tabel', ErrMsg, mtWarning, [mbOK], 0);
    Exit;
  end;

  DdlSql := Trim(GenerateDdlSql);
  if DdlSql = '' then
  begin
    MessageDlg('Tidak Ada Perubahan', 'Belum ada perubahan struktur tabel untuk diterapkan.', mtInformation, [mbOK], 0);
    Exit;
  end;

  // Pemeriksaan keamanan DDL melalui TSafetyGuard (khususnya koneksi PRODUCTION)
  Prof := FConn.GetProfile;
  SafetyRes := TSafetyGuard.CheckDdlSafety(DdlSql, Prof);
  if SafetyRes.RiskLevel <> srNone then
  begin
    if not TDlgProdConfirm.ExecuteConfirm(Self, Prof, DdlSql, SafetyRes) then
    begin
      lblStatus.Caption := 'Eksekusi DDL dibatalkan oleh pengguna.';
      Exit;
    end;
  end;

  Stmts := TSqlTokenizer.SplitStatements(DdlSql, FConn.GetEngineType);
  if Length(Stmts) = 0 then
    Exit;

  PrevCursor := Screen.Cursor;
  Screen.Cursor := crHourGlass;
  try
    try
      for I := 0 to High(Stmts) do
      begin
        if Trim(Stmts[I]) <> '' then
          FConn.ExecuteQuery(Stmts[I], Affected, Elapsed);
      end;

      FLastAppliedTable := Trim(edtTableName.Text);
      AudioMgr.PlayQueryDone;
      ModalResult := mrOk;
    except
      on E: Exception do
      begin
        AudioMgr.PlayQueryError;
        lblStatus.Caption := 'Gagal menerapkan DDL.';
        memDdl.Text := DdlSql;
        pcDesigner.ActivePage := tsDdlPreview;
        MessageDlg('Gagal Menerapkan DDL', E.Message, mtError, [mbOK], 0);
      end;
    end;
  finally
    Screen.Cursor := PrevCursor;
  end;
end;

class function TDlgTableDesigner.ExecuteCreate(AOwner: TComponent;
  const AConn: IDbConnection; const ASchema: string;
  out ACreatedTable: string): Boolean;
var
  Dlg: TDlgTableDesigner;
  EffSchema: string;
begin
  Result := False;
  ACreatedTable := '';
  if (AConn = nil) or (not AConn.IsConnected) then
    Exit;

  EffSchema := Trim(ASchema);
  if EffSchema = '' then
  begin
    case AConn.GetEngineType of
      deSQLite:     EffSchema := 'main';
      dePostgreSQL: EffSchema := 'public';
    else
      EffSchema := AConn.GetCurrentDatabase;
    end;
  end;

  Dlg := TDlgTableDesigner.Create(AOwner);
  try
    Dlg.FConn   := AConn;
    Dlg.FMode   := tdmCreate;
    Dlg.FSchema := EffSchema;

    Dlg.Caption            := 'Buat Tabel Baru - ' + EffSchema;
    Dlg.lblTitle.Caption   := 'Buat Tabel Baru';
    Dlg.lblStatus.Caption  := 'Mode: Buat Tabel Baru';
    Dlg.edtSchema.Text     := EffSchema;
    Dlg.edtTableName.Text  := 'tabel_baru';
    Dlg.ConfigureEngineControls;
    Dlg.AddDefaultIdColumn;

    if Dlg.ShowModal = mrOk then
    begin
      ACreatedTable := Dlg.FLastAppliedTable;
      Result := True;
    end;
  finally
    Dlg.Free;
  end;
end;

class function TDlgTableDesigner.ExecuteAlter(AOwner: TComponent;
  const AConn: IDbConnection; const ASchema, ATable: string;
  out AFinalTable: string): Boolean;
var
  Dlg: TDlgTableDesigner;
  Dialect: IDbDialect;
  Def: TTableDef;
begin
  Result := False;
  AFinalTable := '';
  if (AConn = nil) or (not AConn.IsConnected) or (Trim(ATable) = '') then
    Exit;

  Dialect := TDbDriverFactory.GetDialect(AConn.GetEngineType);
  Def := Dialect.DescribeTable(AConn, ASchema, ATable);
  if Def.Meta.IsView then
  begin
    MessageDlg('Tidak Didukung', 'Visual Table Designer hanya mendukung tabel, bukan View.', mtInformation, [mbOK], 0);
    Exit;
  end;

  Dlg := TDlgTableDesigner.Create(AOwner);
  try
    Dlg.FConn   := AConn;
    Dlg.FMode   := tdmAlter;
    Dlg.FSchema := Def.Meta.Schema;
    Dlg.FOldDef := Def;

    Dlg.Caption           := 'Desain Tabel - ' + Def.Meta.Name;
    Dlg.lblTitle.Caption  := 'Desain Struktur Tabel: ' + Def.Meta.Name;
    Dlg.lblStatus.Caption := 'Mode: Ubah Struktur Tabel (ALTER)';
    Dlg.ConfigureEngineControls;
    Dlg.LoadTableDefToUI(Def);

    if Dlg.ShowModal = mrOk then
    begin
      AFinalTable := Dlg.FLastAppliedTable;
      Result := True;
    end;
  finally
    Dlg.Free;
  end;
end;

end.
