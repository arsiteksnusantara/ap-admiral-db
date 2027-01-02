unit uDlgRowEdit;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, Dialogs, StdCtrls, ExtCtrls,
  uAppConstants, uDbTypes, uDbInterfaces, uDrvFactory, uWin32LightStyle;

type
  TRowEditMode = (remInsert, remEdit);

  TRowCellValue = record
    ColumnName: string;
    Value: string;
    IsNull: Boolean;
  end;
  TRowCellValueArray = array of TRowCellValue;

  TFieldRowControl = record
    ColIndex: Integer;
    Panel: TPanel;
    LblName: TLabel;
    LblType: TLabel;
    EdtValue: TEdit;
    ChkNull: TCheckBox;
  end;

  // =========================================================================
  // DIALOG INSERT / EDIT BARIS DATA (ROW CRUD BERBASIS PRIMARY KEY)
  // Menghasilkan SQL INSERT / UPDATE / DELETE dengan pratinjau langsung
  // =========================================================================
  TDlgRowEdit = class(TForm)
    btnCancel: TButton;
    btnOk: TButton;
    btnReset: TButton;
    lblHint: TLabel;
    lblPreview: TLabel;
    lblSubtitle: TLabel;
    lblTitle: TLabel;
    memSqlPreview: TMemo;
    pnlFooter: TPanel;
    pnlHeader: TPanel;
    pnlPreview: TPanel;
    sbFields: TScrollBox;
    splPreview: TSplitter;
    procedure btnOkClick(Sender: TObject);
    procedure btnResetClick(Sender: TObject);
    procedure FormCreate(Sender: TObject);
    procedure FormShow(Sender: TObject);
  private
    FEngine: TDbEngineType;
    FSchema: string;
    FTable: string;
    FTableDef: TTableDef;
    FMode: TRowEditMode;
    FInitialValues: TRowCellValueArray;
    FFieldRows: array of TFieldRowControl;
    FUpdatingUI: Boolean;
    FGeneratedSql: string;

    procedure BuildFieldControls;
    procedure LoadInitialValues;
    procedure OnFieldValueChange(Sender: TObject);
    procedure OnNullCheckChange(Sender: TObject);
    procedure UpdateSqlPreview;
    function FindInitialValueIndex(const AColName: string): Integer;
    function CollectCurrentValues: TRowCellValueArray;
    function ValidateInputs(out AErrorMsg: string): Boolean;

    class function QuoteQualifiedTable(const ADialect: IDbDialect;
      const ASchema, ATable: string): string; inline;
    class function IsNumericRawType(const ARawType: string): Boolean;
    class function IsBooleanRawType(const ARawType: string): Boolean;
    class function FormatSqlLiteral(const ADialect: IDbDialect;
      const ACol: TColumnMeta; const AVal: string; AIsNull: Boolean): string;
    class function BuildWhereClause(const ADialect: IDbDialect;
      const ATableDef: TTableDef; const AOrigValues: TRowCellValueArray): string;
  public
    class function ExecuteEdit(AOwner: TComponent; AEngine: TDbEngineType;
      const ASchema, ATable: string; const ATableDef: TTableDef;
      AMode: TRowEditMode; const AInitialValues: TRowCellValueArray;
      out AGeneratedSql: string): Boolean;

    class function BuildDeleteSql(AEngine: TDbEngineType;
      const ASchema, ATable: string; const ATableDef: TTableDef;
      const ARowValues: TRowCellValueArray): string;
  end;

implementation

{$R *.lfm}

{ TDlgRowEdit }

procedure TDlgRowEdit.FormCreate(Sender: TObject);
begin
  FUpdatingUI := False;
  FGeneratedSql := '';
  FFieldRows := nil;
end;

procedure TDlgRowEdit.FormShow(Sender: TObject);
begin
  LightStyle.ApplyWindowChrome(Handle);
  if (Length(FFieldRows) > 0) and (FFieldRows[0].EdtValue <> nil) and
     FFieldRows[0].EdtValue.CanFocus then
    FFieldRows[0].EdtValue.SetFocus;
end;

class function TDlgRowEdit.QuoteQualifiedTable(const ADialect: IDbDialect;
  const ASchema, ATable: string): string; inline;
var
  S, T: string;
begin
  S := Trim(ASchema);
  T := Trim(ATable);
  if S <> '' then
    Result := ADialect.QuoteIdent(S) + '.' + ADialect.QuoteIdent(T)
  else
    Result := ADialect.QuoteIdent(T);
end;

class function TDlgRowEdit.IsNumericRawType(const ARawType: string): Boolean;
var
  U: string;
begin
  U := UpperCase(Trim(ARawType));
  Result :=
    (Pos('INT', U) > 0) or
    (Pos('DECIMAL', U) > 0) or
    (Pos('NUMERIC', U) > 0) or
    (Pos('FLOAT', U) > 0) or
    (Pos('DOUBLE', U) > 0) or
    (Pos('REAL', U) > 0) or
    (Pos('SERIAL', U) > 0) or
    (Pos('MONEY', U) > 0);
end;

class function TDlgRowEdit.IsBooleanRawType(const ARawType: string): Boolean;
var
  U: string;
begin
  U := UpperCase(Trim(ARawType));
  Result := (U = 'BOOL') or (U = 'BOOLEAN') or (Pos('BOOL', U) = 1);
end;

class function TDlgRowEdit.FormatSqlLiteral(const ADialect: IDbDialect;
  const ACol: TColumnMeta; const AVal: string; AIsNull: Boolean): string;
var
  Trimmed, UpperVal: string;
  IntVal: Int64;
  FltVal: Double;
  FS: TFormatSettings;
begin
  if AIsNull then
    Exit('NULL');

  Trimmed := Trim(AVal);

  if IsBooleanRawType(ACol.RawTypeName) then
  begin
    UpperVal := UpperCase(Trimmed);
    if (UpperVal = 'TRUE') or (UpperVal = 'T') or (UpperVal = '1') or (UpperVal = 'YES') then
      Exit('TRUE')
    else if (UpperVal = 'FALSE') or (UpperVal = 'F') or (UpperVal = '0') or (UpperVal = 'NO') then
      Exit('FALSE');
  end;

  if IsNumericRawType(ACol.RawTypeName) and (Trimmed <> '') then
  begin
    if TryStrToInt64(Trimmed, IntVal) then
      Exit(Trimmed);

    FS := DefaultFormatSettings;
    FS.DecimalSeparator := '.';
    if TryStrToFloat(Trimmed, FltVal, FS) then
      Exit(Trimmed);
  end;

  Result := ADialect.EscapeLiteral(AVal);
end;

class function TDlgRowEdit.BuildWhereClause(const ADialect: IDbDialect;
  const ATableDef: TTableDef; const AOrigValues: TRowCellValueArray): string;
var
  I, J: Integer;
  HasPk, UseCol: Boolean;
  ColVal: TRowCellValue;
  Found: Boolean;
  Cond: string;
begin
  Result := '';
  HasPk := False;
  for I := 0 to High(ATableDef.Columns) do
    if ATableDef.Columns[I].IsPrimaryKey then
    begin
      HasPk := True;
      Break;
    end;

  for I := 0 to High(ATableDef.Columns) do
  begin
    UseCol := (not HasPk) or ATableDef.Columns[I].IsPrimaryKey;
    if not UseCol then
      Continue;

    Found := False;
    ColVal := Default(TRowCellValue);
    for J := 0 to High(AOrigValues) do
    begin
      if SameText(AOrigValues[J].ColumnName, ATableDef.Columns[I].Name) then
      begin
        ColVal := AOrigValues[J];
        Found := True;
        Break;
      end;
    end;
    if not Found then
      Continue;

    if ColVal.IsNull then
      Cond := ADialect.QuoteIdent(ATableDef.Columns[I].Name) + ' IS NULL'
    else
      Cond := ADialect.QuoteIdent(ATableDef.Columns[I].Name) + ' = ' +
        FormatSqlLiteral(ADialect, ATableDef.Columns[I], ColVal.Value, False);

    if Result <> '' then
      Result := Result + ' AND ';
    Result := Result + Cond;
  end;
end;

function TDlgRowEdit.FindInitialValueIndex(const AColName: string): Integer;
var
  I: Integer;
begin
  for I := 0 to High(FInitialValues) do
    if SameText(FInitialValues[I].ColumnName, AColName) then
      Exit(I);
  Result := -1;
end;

procedure TDlgRowEdit.BuildFieldControls;
var
  I, N, TopPos: Integer;
  Col: TColumnMeta;
  RowPnl: TPanel;
  LblN, LblT: TLabel;
  Edt: TEdit;
  Chk: TCheckBox;
  TypeHint, NameCap: string;
begin
  sbFields.DisableAlign;
  try
    while sbFields.ControlCount > 0 do
      sbFields.Controls[0].Free;

    N := Length(FTableDef.Columns);
    SetLength(FFieldRows, N);
    TopPos := 8;

    for I := 0 to N - 1 do
    begin
      Col := FTableDef.Columns[I];

      RowPnl := TPanel.Create(sbFields);
      RowPnl.Parent := sbFields;
      RowPnl.SetBounds(8, TopPos, sbFields.ClientWidth - 28, 36);
      RowPnl.Anchors := [akTop, akLeft, akRight];
      RowPnl.BevelOuter := bvNone;
      if (I mod 2) = 1 then
        RowPnl.Color := TColor(CLR_UI_ALT_ROW)
      else
        RowPnl.Color := clWhite;
      RowPnl.ParentBackground := False;
      RowPnl.ParentColor := False;

      NameCap := Col.Name;
      if Col.IsPrimaryKey then
        NameCap := 'PK  ' + NameCap;

      LblN := TLabel.Create(RowPnl);
      LblN.Parent := RowPnl;
      LblN.SetBounds(8, 3, 185, 16);
      LblN.AutoSize := False;
      LblN.Caption := NameCap;
      if Col.IsPrimaryKey then
      begin
        LblN.Font.Style := [fsBold];
        LblN.Font.Color := TColor(LightStyle.Palette.Accent);
      end
      else
        LblN.Font.Color := TColor(LightStyle.Palette.TextPrimary);

      TypeHint := Trim(Col.RawTypeName);
      if TypeHint = '' then
        TypeHint := 'TEXT';
      if Col.IsAutoIncrement then
        TypeHint := TypeHint + ' (AUTO)';
      if not Col.IsNullable then
        TypeHint := TypeHint + ' *';

      LblT := TLabel.Create(RowPnl);
      LblT.Parent := RowPnl;
      LblT.SetBounds(8, 19, 185, 14);
      LblT.AutoSize := False;
      LblT.Caption := TypeHint;
      LblT.Font.Height := -10;
      LblT.Font.Color := TColor(LightStyle.Palette.TextMuted);

      Chk := TCheckBox.Create(RowPnl);
      Chk.Parent := RowPnl;
      Chk.SetBounds(RowPnl.Width - 62, 8, 56, 20);
      Chk.Anchors := [akTop, akRight];
      Chk.Caption := 'NULL';
      Chk.Tag := I;
      Chk.Enabled := Col.IsNullable or (FMode = remInsert);
      Chk.OnChange := @OnNullCheckChange;

      Edt := TEdit.Create(RowPnl);
      Edt.Parent := RowPnl;
      Edt.SetBounds(200, 6, RowPnl.Width - 270, 24);
      Edt.Anchors := [akTop, akLeft, akRight];
      Edt.Tag := I;
      if Col.IsAutoIncrement and (FMode = remInsert) then
        Edt.TextHint := '(otomatis jika dikosongkan)'
      else if Trim(Col.DefaultValue) <> '' then
        Edt.TextHint := 'Default: ' + Trim(Col.DefaultValue);
      Edt.OnChange := @OnFieldValueChange;

      FFieldRows[I].ColIndex := I;
      FFieldRows[I].Panel    := RowPnl;
      FFieldRows[I].LblName  := LblN;
      FFieldRows[I].LblType  := LblT;
      FFieldRows[I].EdtValue := Edt;
      FFieldRows[I].ChkNull  := Chk;

      Inc(TopPos, 38);
    end;
  finally
    sbFields.EnableAlign;
  end;
end;

procedure TDlgRowEdit.LoadInitialValues;
var
  I, InitIdx: Integer;
  Col: TColumnMeta;
  IsNullVal: Boolean;
  ValStr: string;
begin
  FUpdatingUI := True;
  try
    for I := 0 to High(FFieldRows) do
    begin
      Col := FTableDef.Columns[I];
      InitIdx := FindInitialValueIndex(Col.Name);

      if InitIdx >= 0 then
      begin
        ValStr    := FInitialValues[InitIdx].Value;
        IsNullVal := FInitialValues[InitIdx].IsNull;
      end
      else
      begin
        ValStr    := '';
        IsNullVal := (FMode = remInsert) and Col.IsNullable and
                     (not Col.IsAutoIncrement) and (Trim(Col.DefaultValue) = '');
      end;

      FFieldRows[I].ChkNull.Checked := IsNullVal;
      if IsNullVal then
      begin
        FFieldRows[I].EdtValue.Text := '';
        FFieldRows[I].EdtValue.Enabled := False;
      end
      else
      begin
        FFieldRows[I].EdtValue.Text := ValStr;
        FFieldRows[I].EdtValue.Enabled := True;
      end;
    end;
  finally
    FUpdatingUI := False;
  end;

  UpdateSqlPreview;
end;

procedure TDlgRowEdit.OnFieldValueChange(Sender: TObject);
begin
  if FUpdatingUI then
    Exit;
  UpdateSqlPreview;
end;

procedure TDlgRowEdit.OnNullCheckChange(Sender: TObject);
var
  Idx: Integer;
  Chk: TCheckBox;
begin
  if FUpdatingUI or (not (Sender is TCheckBox)) then
    Exit;

  Chk := TCheckBox(Sender);
  Idx := Chk.Tag;
  if (Idx < 0) or (Idx > High(FFieldRows)) then
    Exit;

  FUpdatingUI := True;
  try
    FFieldRows[Idx].EdtValue.Enabled := not Chk.Checked;
    if Chk.Checked then
      FFieldRows[Idx].EdtValue.Text := '';
  finally
    FUpdatingUI := False;
  end;

  UpdateSqlPreview;
end;

function TDlgRowEdit.CollectCurrentValues: TRowCellValueArray;
var
  I: Integer;
begin
  SetLength(Result, Length(FFieldRows));
  for I := 0 to High(FFieldRows) do
  begin
    Result[I].ColumnName := FTableDef.Columns[I].Name;
    Result[I].IsNull     := FFieldRows[I].ChkNull.Checked;
    if Result[I].IsNull then
      Result[I].Value := ''
    else
      Result[I].Value := FFieldRows[I].EdtValue.Text;
  end;
end;

procedure TDlgRowEdit.UpdateSqlPreview;
var
  Dialect: IDbDialect;
  CurVals: TRowCellValueArray;
  TblRef, ColsPart, ValsPart, SetPart, WherePart: string;
  I, InitIdx: Integer;
  Col: TColumnMeta;
  IsChanged: Boolean;
begin
  Dialect := TDbDriverFactory.GetDialect(FEngine);
  TblRef  := QuoteQualifiedTable(Dialect, FSchema, FTable);
  CurVals := CollectCurrentValues;

  if FMode = remInsert then
  begin
    ColsPart := '';
    ValsPart := '';
    for I := 0 to High(FTableDef.Columns) do
    begin
      Col := FTableDef.Columns[I];
      // Lewati kolom auto-increment atau kolom ber-default bila dikosongkan user
      if (not CurVals[I].IsNull) and (CurVals[I].Value = '') then
      begin
        if Col.IsAutoIncrement or (Trim(Col.DefaultValue) <> '') then
          Continue;
      end;

      if ColsPart <> '' then
      begin
        ColsPart := ColsPart + ', ';
        ValsPart := ValsPart + ', ';
      end;
      ColsPart := ColsPart + Dialect.QuoteIdent(Col.Name);
      ValsPart := ValsPart + FormatSqlLiteral(Dialect, Col, CurVals[I].Value, CurVals[I].IsNull);
    end;

    if ColsPart = '' then
    begin
      if FEngine in [deMySQL, deMariaDB] then
        FGeneratedSql := 'INSERT INTO ' + TblRef + ' () VALUES ();'
      else
        FGeneratedSql := 'INSERT INTO ' + TblRef + ' DEFAULT VALUES;';
    end
    else
      FGeneratedSql := Format('INSERT INTO %s (%s)' + LineEnding + 'VALUES (%s);', [
        TblRef, ColsPart, ValsPart
      ]);
  end
  else
  begin
    SetPart := '';
    for I := 0 to High(FTableDef.Columns) do
    begin
      Col := FTableDef.Columns[I];
      InitIdx := FindInitialValueIndex(Col.Name);

      if InitIdx >= 0 then
        IsChanged := (CurVals[I].IsNull <> FInitialValues[InitIdx].IsNull) or
                     ((not CurVals[I].IsNull) and (CurVals[I].Value <> FInitialValues[InitIdx].Value))
      else
        IsChanged := True;

      if not IsChanged then
        Continue;

      if SetPart <> '' then
        SetPart := SetPart + ',' + LineEnding + '    ';
      SetPart := SetPart + Dialect.QuoteIdent(Col.Name) + ' = ' +
        FormatSqlLiteral(Dialect, Col, CurVals[I].Value, CurVals[I].IsNull);
    end;

    if SetPart = '' then
      FGeneratedSql := '-- Belum ada perubahan nilai pada baris ini.'
    else
    begin
      WherePart := BuildWhereClause(Dialect, FTableDef, FInitialValues);
      if WherePart <> '' then
        FGeneratedSql := Format('UPDATE %s' + LineEnding + 'SET %s' + LineEnding + 'WHERE %s;', [
          TblRef, SetPart, WherePart
        ])
      else
        FGeneratedSql := '-- Tidak dapat membentuk klausa WHERE untuk UPDATE.';
    end;
  end;

  memSqlPreview.Text := FGeneratedSql;
end;

function TDlgRowEdit.ValidateInputs(out AErrorMsg: string): Boolean;
var
  I: Integer;
  Col: TColumnMeta;
begin
  Result := True;
  AErrorMsg := '';

  for I := 0 to High(FFieldRows) do
  begin
    Col := FTableDef.Columns[I];
    if (not Col.IsNullable) and FFieldRows[I].ChkNull.Checked then
    begin
      AErrorMsg := Format('Kolom "%s" bertipe NOT NULL dan tidak boleh bernilai NULL.', [Col.Name]);
      Exit(False);
    end;
  end;

  UpdateSqlPreview;
  if (Trim(FGeneratedSql) = '') or (Copy(Trim(FGeneratedSql), 1, 2) = '--') then
  begin
    AErrorMsg := 'Tidak ada perubahan SQL yang valid untuk disimpan.';
    Exit(False);
  end;
end;

procedure TDlgRowEdit.btnResetClick(Sender: TObject);
begin
  LoadInitialValues;
end;

procedure TDlgRowEdit.btnOkClick(Sender: TObject);
var
  ErrMsg: string;
begin
  if not ValidateInputs(ErrMsg) then
  begin
    MessageDlg('Validasi Input', ErrMsg, mtWarning, [mbOK], 0);
    Exit;
  end;
  ModalResult := mrOk;
end;

class function TDlgRowEdit.ExecuteEdit(AOwner: TComponent;
  AEngine: TDbEngineType; const ASchema, ATable: string;
  const ATableDef: TTableDef; AMode: TRowEditMode;
  const AInitialValues: TRowCellValueArray; out AGeneratedSql: string): Boolean;
var
  Dlg: TDlgRowEdit;
  PkInfo: string;
begin
  Result := False;
  AGeneratedSql := '';

  if Length(ATableDef.Columns) = 0 then
    Exit;

  Dlg := TDlgRowEdit.Create(AOwner);
  try
    Dlg.FEngine        := AEngine;
    Dlg.FSchema        := Trim(ASchema);
    Dlg.FTable         := Trim(ATable);
    Dlg.FTableDef      := ATableDef;
    Dlg.FMode          := AMode;
    Dlg.FInitialValues := Copy(AInitialValues);

    PkInfo := Trim(ATableDef.Meta.PrimaryKey);
    if PkInfo = '' then
      PkInfo := '(tanpa PK - mencocokkan semua kolom)';

    if AMode = remInsert then
    begin
      Dlg.Caption           := 'Tambah Baris Baru - ' + ATable;
      Dlg.lblTitle.Caption  := 'Tambah Baris Baru';
      Dlg.btnOk.Caption     := 'Insert';
    end
    else
    begin
      Dlg.Caption           := 'Edit Baris Data - ' + ATable;
      Dlg.lblTitle.Caption  := 'Edit Baris Data';
      Dlg.btnOk.Caption     := 'Update';
    end;

    Dlg.lblSubtitle.Caption := Format('Tabel: %s | Engine: %s | PK: %s', [
      QuoteQualifiedTable(TDbDriverFactory.GetDialect(AEngine), ASchema, ATable),
      DbEngineToStr(AEngine),
      PkInfo
    ]);

    Dlg.BuildFieldControls;
    Dlg.LoadInitialValues;

    if Dlg.ShowModal = mrOk then
    begin
      AGeneratedSql := Dlg.FGeneratedSql;
      Result := True;
    end;
  finally
    Dlg.Free;
  end;
end;

class function TDlgRowEdit.BuildDeleteSql(AEngine: TDbEngineType;
  const ASchema, ATable: string; const ATableDef: TTableDef;
  const ARowValues: TRowCellValueArray): string;
var
  Dialect: IDbDialect;
  TblRef, WherePart: string;
begin
  Result := '';
  if (Trim(ATable) = '') or (Length(ATableDef.Columns) = 0) then
    Exit;

  Dialect   := TDbDriverFactory.GetDialect(AEngine);
  TblRef    := QuoteQualifiedTable(Dialect, ASchema, ATable);
  WherePart := BuildWhereClause(Dialect, ATableDef, ARowValues);

  if WherePart <> '' then
    Result := Format('DELETE FROM %s WHERE %s;', [TblRef, WherePart]);
end;

end.
