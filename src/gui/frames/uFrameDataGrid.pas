unit uFrameDataGrid;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, Dialogs, ComCtrls, StdCtrls,
  ExtCtrls, Menus, Clipbrd, LCLType,
  uAppConstants, uAppConfig, uDbTypes, uDbInterfaces, uDrvFactory,
  uWorkspaceStore, uSafetyGuard, uDlgRowEdit,
  uExportCsvWorker, uWin32LightStyle;

type
  TGridQueryRequestEvent = procedure(Sender: TObject; const AWhereClause,
    AOrderByClause: string) of object;
  TGridDmlRequestEvent = procedure(Sender: TObject; const ASql,
    AActionLabel: string) of object;

  // =========================================================================
  // VIRTUAL DATA GRID BERPERFORMA TINGGI (OWNERDATA LISTVIEW + PAGING + CSV)
  // Mendukung Row CRUD (INSERT/UPDATE/DELETE berbasis PK), preset filter
  // server-side per tabel (WorkspaceStore), serta custom paint NULL & angka
  // =========================================================================
  TFrameDataGrid = class(TFrame)
    btnAddRow: TButton;
    btnApplyFilter: TButton;
    btnClearFilter: TButton;
    btnDeleteRow: TButton;
    btnDelPreset: TButton;
    btnEditRow: TButton;
    btnExportCsv: TButton;
    btnFirst: TButton;
    btnLast: TButton;
    btnNext: TButton;
    btnPrev: TButton;
    btnRefresh: TButton;
    btnSavePreset: TButton;
    cbFilterPresets: TComboBox;
    dlgSaveCsv: TSaveDialog;
    edtFilter: TEdit;
    lblPageInfo: TLabel;
    lblRowStatus: TLabel;
    lblSelectionStatus: TLabel;
    lvData: TListView;
    miAddRow: TMenuItem;
    miCopyCell: TMenuItem;
    miCopyInsert: TMenuItem;
    miCopyRow: TMenuItem;
    miDeleteRow: TMenuItem;
    miEditRow: TMenuItem;
    miExportCsv: TMenuItem;
    miSep1: TMenuItem;
    miSepCrud: TMenuItem;
    pmGrid: TPopupMenu;
    pnlFilterBar: TPanel;
    pnlStatus: TPanel;
    pnlToolbar: TPanel;
    procedure btnAddRowClick(Sender: TObject);
    procedure btnApplyFilterClick(Sender: TObject);
    procedure btnClearFilterClick(Sender: TObject);
    procedure btnDeleteRowClick(Sender: TObject);
    procedure btnDelPresetClick(Sender: TObject);
    procedure btnEditRowClick(Sender: TObject);
    procedure btnExportCsvClick(Sender: TObject);
    procedure btnFirstClick(Sender: TObject);
    procedure btnLastClick(Sender: TObject);
    procedure btnNextClick(Sender: TObject);
    procedure btnPrevClick(Sender: TObject);
    procedure btnRefreshClick(Sender: TObject);
    procedure btnSavePresetClick(Sender: TObject);
    procedure cbFilterPresetsChange(Sender: TObject);
    procedure edtFilterKeyDown(Sender: TObject; var Key: Word;
      Shift: TShiftState);
    procedure lvDataColumnClick(Sender: TObject; Column: TListColumn);
    procedure lvDataCustomDrawItem(Sender: TCustomListView; Item: TListItem;
      State: TCustomDrawState; var DefaultDraw: Boolean);
    procedure lvDataCustomDrawSubItem(Sender: TCustomListView; Item: TListItem;
      SubItem: Integer; State: TCustomDrawState; var DefaultDraw: Boolean);
    procedure lvDataData(Sender: TObject; Item: TListItem);
    procedure lvDataDblClick(Sender: TObject);
    procedure lvDataKeyDown(Sender: TObject; var Key: Word;
      Shift: TShiftState);
    procedure lvDataSelectItem(Sender: TObject; Item: TListItem;
      Selected: Boolean);
    procedure miCopyCellClick(Sender: TObject);
    procedure miCopyInsertClick(Sender: TObject);
    procedure miCopyRowClick(Sender: TObject);
    procedure pmGridPopup(Sender: TObject);
  private
    FResultSet: IDbResultSet;
    FIsNumericCol: array of Boolean;
    FConnId: string;
    FEngine: TDbEngineType;
    FSchemaName: string;
    FTableName: string;
    FTableDef: TTableDef;
    FPresets: TTableFilterPresetArray;
    FUpdatingPresets: Boolean;
    FElapsedMs: Double;
    FPageSize: Integer;
    FCurrentPage: Integer;
    FTotalPages: Integer;
    FPageOffset: Int64;
    FSortColIdx: Integer;
    FSortDesc: Boolean;
    FCustomOrderBy: string;
    FThemeApplied: Boolean;
    FExportWorker: TExportCsvWorker;
    FOnQueryRequest: TGridQueryRequestEvent;
    FOnRefreshRequest: TNotifyEvent;
    FOnExecuteDmlRequest: TGridDmlRequestEvent;

    function CanMutateTable: Boolean; inline;
    procedure UpdateCrudButtons;
    procedure ReloadFilterPresets(ASelectPresetId: Int64 = 0);
    function ExtractRowValues(ARowIdx: Int64): TRowCellValueArray;
    procedure ShowRowDetailsDialog(ARowIdx: Int64);

    procedure RebuildColumns;
    procedure GoToPage(APage: Integer);
    procedure UpdatePagingAndStatus;
    procedure UpdateSelectionStatus;
    procedure UpdateColumnSortCaptions;
    function BuildOrderByClause: string;
    function GetEffectiveOrderByClause: string;
    function FormatCellDisplay(ARow: Int64; ACol: Integer): string;
    procedure ApplyCellPaintStyle(ACanvas: TCanvas; ARow: Int64;
      ACol: Integer; AIsAltRow, AIsSelected, AIsHot: Boolean); inline;
    procedure OnExportProgress(ARowsExported, ABytesWritten: Int64);
    procedure OnExportCompleted(const AResult: TExportCsvResult);
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;

    procedure ApplyLightTheme;
    procedure ClearData;
    procedure SetTableContext(const AConnId: string; const ATableDef: TTableDef);
    procedure ClearTableContext;
    procedure BindResultSet(const AResultSet: IDbResultSet;
      AElapsedMs: Double = 0.0; AEngine: TDbEngineType = deSQLite;
      const ASchema: string = ''; const ATable: string = '');
    procedure SetFilterText(const AWhere: string);
    procedure AddNewRow;
    procedure EditSelectedRow;
    procedure DeleteSelectedRows;
    procedure CancelActiveExport;

    property ResultSet: IDbResultSet read FResultSet;
    property PageSize: Integer read FPageSize write FPageSize;
    property CurrentPage: Integer read FCurrentPage;
    property TotalPages: Integer read FTotalPages;
    property OnQueryRequest: TGridQueryRequestEvent read FOnQueryRequest write FOnQueryRequest;
    property OnRefreshRequest: TNotifyEvent read FOnRefreshRequest write FOnRefreshRequest;
    property OnExecuteDmlRequest: TGridDmlRequestEvent read FOnExecuteDmlRequest write FOnExecuteDmlRequest;
  end;

implementation

{$R *.lfm}

const
  NULL_DISPLAY_TEXT   = '(NULL)';
  MAX_CELL_PREVIEW    = 256;
  AUTOSIZE_SAMPLE_MAX = 40;

{ TFrameDataGrid }

constructor TFrameDataGrid.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FResultSet := nil;
  FIsNumericCol := nil;
  FConnId := '';
  FEngine := deSQLite;
  FSchemaName := '';
  FTableName := '';
  FTableDef := Default(TTableDef);
  FPresets := nil;
  FUpdatingPresets := False;
  FElapsedMs := 0.0;
  FPageSize := AppConfig.Query.DefaultPageSize;
  if FPageSize < 50 then
    FPageSize := 1000;
  FCurrentPage := 0;
  FTotalPages := 0;
  FPageOffset := 0;
  FSortColIdx := -1;
  FSortDesc := False;
  FCustomOrderBy := '';
  FThemeApplied := False;
  FExportWorker := nil;
end;

destructor TFrameDataGrid.Destroy;
begin
  CancelActiveExport;
  FResultSet := nil;
  FIsNumericCol := nil;
  FPresets := nil;
  inherited Destroy;
end;

procedure TFrameDataGrid.ApplyLightTheme;
begin
  if FThemeApplied then
    Exit;
  if lvData.HandleAllocated then
  begin
    LightStyle.StyleListView(lvData.Handle, True);
    FThemeApplied := True;
  end;
end;

procedure TFrameDataGrid.CancelActiveExport;
begin
  if FExportWorker <> nil then
  begin
    FExportWorker.CancelExport;
    FExportWorker := nil;
  end;
end;

function TFrameDataGrid.CanMutateTable: Boolean; inline;
begin
  Result :=
    (FTableName <> '') and
    (not FTableDef.Meta.IsView) and
    (Length(FTableDef.Columns) > 0) and
    Assigned(FOnExecuteDmlRequest);
end;

procedure TFrameDataGrid.UpdateCrudButtons;
var
  CanEdit, HasSel: Boolean;
begin
  CanEdit := CanMutateTable;
  HasSel  := (FResultSet <> nil) and (lvData.Selected <> nil);

  btnAddRow.Enabled    := CanEdit;
  btnEditRow.Enabled   := CanEdit and HasSel and (lvData.SelCount = 1);
  btnDeleteRow.Enabled := CanEdit and HasSel;
end;

procedure TFrameDataGrid.ReloadFilterPresets(ASelectPresetId: Int64);
var
  I, SelIdx: Integer;
  CanUsePresets: Boolean;
begin
  FUpdatingPresets := True;
  try
    cbFilterPresets.Items.Clear;
    FPresets := nil;

    CanUsePresets := (FConnId <> '') and (FTableName <> '');
    if not CanUsePresets then
    begin
      cbFilterPresets.Items.Add('(Preset Filter...)');
      cbFilterPresets.ItemIndex := 0;
      cbFilterPresets.Enabled := False;
      btnSavePreset.Enabled := False;
      btnDelPreset.Enabled := False;
      Exit;
    end;

    FPresets := WorkspaceStore.ListTableFilterPresets(FConnId, FSchemaName, FTableName);
    cbFilterPresets.Items.Add('(Preset Filter...)');
    SelIdx := 0;

    for I := 0 to High(FPresets) do
    begin
      cbFilterPresets.Items.Add(FPresets[I].PresetName);
      if (ASelectPresetId > 0) and (FPresets[I].Id = ASelectPresetId) then
        SelIdx := I + 1;
    end;

    cbFilterPresets.ItemIndex := SelIdx;
    cbFilterPresets.Enabled := Length(FPresets) > 0;
    btnSavePreset.Enabled := True;
    btnDelPreset.Enabled := SelIdx > 0;
  finally
    FUpdatingPresets := False;
  end;
end;

procedure TFrameDataGrid.SetTableContext(const AConnId: string;
  const ATableDef: TTableDef);
begin
  FConnId     := Trim(AConnId);
  FTableDef   := ATableDef;
  FSchemaName := Trim(ATableDef.Meta.Schema);
  FTableName  := Trim(ATableDef.Meta.Name);
  ReloadFilterPresets;
  UpdateCrudButtons;
end;

procedure TFrameDataGrid.ClearTableContext;
begin
  FConnId := '';
  FTableDef := Default(TTableDef);
  FCustomOrderBy := '';
  ReloadFilterPresets;
  UpdateCrudButtons;
end;

procedure TFrameDataGrid.ClearData;
begin
  ApplyLightTheme;
  FResultSet := nil;
  FIsNumericCol := nil;
  FElapsedMs := 0.0;
  FCurrentPage := 0;
  FTotalPages := 0;
  FPageOffset := 0;
  FSortColIdx := -1;
  FSortDesc := False;
  FCustomOrderBy := '';

  lvData.BeginUpdate;
  try
    lvData.Items.Count := 0;
    lvData.Columns.Clear;
  finally
    lvData.EndUpdate;
  end;

  UpdatePagingAndStatus;
  UpdateCrudButtons;
  lblSelectionStatus.Caption := '';
end;

procedure TFrameDataGrid.SetFilterText(const AWhere: string);
begin
  edtFilter.Text := AWhere;
end;

procedure TFrameDataGrid.BindResultSet(const AResultSet: IDbResultSet;
  AElapsedMs: Double; AEngine: TDbEngineType; const ASchema, ATable: string);
var
  TotalRows: Int64;
  TableChanged: Boolean;
begin
  ApplyLightTheme;

  TableChanged :=
    (not SameText(FSchemaName, Trim(ASchema))) or
    (not SameText(FTableName, Trim(ATable)));

  FResultSet  := AResultSet;
  FElapsedMs  := AElapsedMs;
  FEngine     := AEngine;
  FSchemaName := Trim(ASchema);
  FTableName  := Trim(ATable);

  if TableChanged then
  begin
    FCustomOrderBy := '';
    FSortColIdx := -1;
    FSortDesc := False;
    if (FTableName = '') or (not SameText(FTableDef.Meta.Name, FTableName)) then
      FTableDef := Default(TTableDef);
    ReloadFilterPresets;
  end;

  if AppConfig.Query.DefaultPageSize >= 50 then
    FPageSize := AppConfig.Query.DefaultPageSize;

  if (FResultSet = nil) or (FResultSet.GetFieldCount <= 0) then
  begin
    ClearData;
    lblRowStatus.Caption := Format('0 baris | %.2f ms', [FElapsedMs]);
    Exit;
  end;

  RebuildColumns;

  TotalRows := FResultSet.GetRowCount;
  if TotalRows <= 0 then
  begin
    FTotalPages := 0;
    FCurrentPage := 0;
    FPageOffset := 0;
    lvData.Items.Count := 0;
    UpdatePagingAndStatus;
  end
  else
  begin
    FTotalPages := Integer((TotalRows + FPageSize - 1) div FPageSize);
    GoToPage(1);
  end;

  UpdateCrudButtons;
  lblSelectionStatus.Caption := '';
end;

procedure TFrameDataGrid.RebuildColumns;
var
  ColCount, C, SampleRows, R, MaxChars, CurLen, WidthPx: Integer;
  Col: TListColumn;
  ColName, Val: string;
  IsNum: Boolean;
begin
  lvData.BeginUpdate;
  try
    lvData.Items.Count := 0;
    lvData.Columns.Clear;
    FIsNumericCol := nil;

    if FResultSet = nil then
      Exit;

    ColCount := FResultSet.GetFieldCount;
    SetLength(FIsNumericCol, ColCount);

    SampleRows := FResultSet.GetRowCount;
    if SampleRows > AUTOSIZE_SAMPLE_MAX then
      SampleRows := AUTOSIZE_SAMPLE_MAX;

    for C := 0 to ColCount - 1 do
    begin
      ColName := FResultSet.GetFieldName(C);
      MaxChars := Length(ColName);

      for R := 0 to SampleRows - 1 do
      begin
        if FResultSet.IsNull(R, C) then
          CurLen := Length(NULL_DISPLAY_TEXT)
        else
        begin
          Val := FResultSet.GetString(R, C);
          CurLen := Length(Val);
          if CurLen > 42 then
            CurLen := 42;
        end;
        if CurLen > MaxChars then
          MaxChars := CurLen;
      end;

      WidthPx := LightStyle.Scale((MaxChars * 8) + 26);
      if WidthPx < LightStyle.Scale(68) then
        WidthPx := LightStyle.Scale(68)
      else if WidthPx > LightStyle.Scale(320) then
        WidthPx := LightStyle.Scale(320);

      IsNum := FResultSet.GetFieldType(C) in [ftInteger, ftBigInt, ftFloat, ftDecimal];
      FIsNumericCol[C] := IsNum;

      Col := lvData.Columns.Add;
      Col.Caption := ColName;
      Col.Width := WidthPx;
      if IsNum then
        Col.Alignment := taRightJustify
      else
        Col.Alignment := taLeftJustify;
    end;

    UpdateColumnSortCaptions;
  finally
    lvData.EndUpdate;
  end;
end;

procedure TFrameDataGrid.GoToPage(APage: Integer);
var
  TotalRows, PageRows: Int64;
begin
  if (FResultSet = nil) or (FTotalPages <= 0) then
  begin
    FCurrentPage := 0;
    FPageOffset := 0;
    lvData.Items.Count := 0;
    UpdatePagingAndStatus;
    UpdateCrudButtons;
    Exit;
  end;

  if APage < 1 then
    APage := 1
  else if APage > FTotalPages then
    APage := FTotalPages;

  FCurrentPage := APage;
  FPageOffset := Int64(FCurrentPage - 1) * FPageSize;

  TotalRows := FResultSet.GetRowCount;
  PageRows := TotalRows - FPageOffset;
  if PageRows > FPageSize then
    PageRows := FPageSize
  else if PageRows < 0 then
    PageRows := 0;

  lvData.BeginUpdate;
  try
    lvData.ClearSelection;
    lvData.Items.Count := Integer(PageRows);
    if PageRows > 0 then
      lvData.Items[0].MakeVisible(False);
  finally
    lvData.EndUpdate;
  end;
  lvData.Invalidate;

  UpdatePagingAndStatus;
  UpdateCrudButtons;
  lblSelectionStatus.Caption := '';
end;

procedure TFrameDataGrid.UpdatePagingAndStatus;
var
  TotalRows, StartRow, EndRow: Int64;
  HasData: Boolean;
begin
  HasData := (FResultSet <> nil) and (FResultSet.GetRowCount > 0);
  if HasData then
    TotalRows := FResultSet.GetRowCount
  else
    TotalRows := 0;

  btnFirst.Enabled     := HasData and (FCurrentPage > 1);
  btnPrev.Enabled      := HasData and (FCurrentPage > 1);
  btnNext.Enabled      := HasData and (FCurrentPage < FTotalPages);
  btnLast.Enabled      := HasData and (FCurrentPage < FTotalPages);
  btnExportCsv.Enabled := HasData or (FExportWorker <> nil);

  if HasData then
  begin
    lblPageInfo.Caption := Format('Hal %d / %d', [FCurrentPage, FTotalPages]);
    StartRow := FPageOffset + 1;
    EndRow := FPageOffset + lvData.Items.Count;
    lblRowStatus.Caption := Format('Baris %s - %s dari %s | %d kolom | %.2f ms', [
      FormatFloat('#,##0', StartRow),
      FormatFloat('#,##0', EndRow),
      FormatFloat('#,##0', TotalRows),
      FResultSet.GetFieldCount,
      FElapsedMs
    ]);
  end
  else
  begin
    lblPageInfo.Caption := 'Hal 0 / 0';
    lblRowStatus.Caption := Format('0 baris | %.2f ms', [FElapsedMs]);
  end;
end;

procedure TFrameDataGrid.UpdateSelectionStatus;
var
  SelCnt: Integer;
begin
  SelCnt := lvData.SelCount;
  if SelCnt <= 0 then
    lblSelectionStatus.Caption := ''
  else if SelCnt = 1 then
    lblSelectionStatus.Caption := Format('Baris #%s dipilih', [
      FormatFloat('#,##0', FPageOffset + lvData.Selected.Index + 1)
    ])
  else
    lblSelectionStatus.Caption := Format('%d baris dipilih', [SelCnt]);

  UpdateCrudButtons;
end;

procedure TFrameDataGrid.UpdateColumnSortCaptions;
var
  I: Integer;
  BaseName: string;
begin
  if FResultSet = nil then
    Exit;

  for I := 0 to lvData.Columns.Count - 1 do
  begin
    if I < FResultSet.GetFieldCount then
      BaseName := FResultSet.GetFieldName(I)
    else
      Continue;

    if I = FSortColIdx then
    begin
      if FSortDesc then
        lvData.Columns[I].Caption := BaseName + ' ▼'
      else
        lvData.Columns[I].Caption := BaseName + ' ▲';
    end
    else
      lvData.Columns[I].Caption := BaseName;
  end;
end;

function TFrameDataGrid.BuildOrderByClause: string;
var
  Dialect: IDbDialect;
begin
  Result := '';
  if (FResultSet = nil) or (FSortColIdx < 0) or (FSortColIdx >= FResultSet.GetFieldCount) then
    Exit;

  Dialect := TDbDriverFactory.GetDialect(FEngine);
  Result := Dialect.QuoteIdent(FResultSet.GetFieldName(FSortColIdx));
  if FSortDesc then
    Result := Result + ' DESC'
  else
    Result := Result + ' ASC';
end;

function TFrameDataGrid.GetEffectiveOrderByClause: string;
begin
  if Trim(FCustomOrderBy) <> '' then
    Result := Trim(FCustomOrderBy)
  else
    Result := BuildOrderByClause;
end;

function TFrameDataGrid.ExtractRowValues(ARowIdx: Int64): TRowCellValueArray;
var
  C, ColCount: Integer;
begin
  Result := nil;
  if (FResultSet = nil) or (ARowIdx < 0) or (ARowIdx >= FResultSet.GetRowCount) then
    Exit;

  ColCount := FResultSet.GetFieldCount;
  SetLength(Result, ColCount);
  for C := 0 to ColCount - 1 do
  begin
    Result[C].ColumnName := FResultSet.GetFieldName(C);
    Result[C].IsNull     := FResultSet.IsNull(ARowIdx, C);
    if Result[C].IsNull then
      Result[C].Value := ''
    else
      Result[C].Value := FResultSet.GetString(ARowIdx, C);
  end;
end;

procedure TFrameDataGrid.ShowRowDetailsDialog(ARowIdx: Int64);
var
  C, ColCount: Integer;
  SB: TStringBuilder;
begin
  if (FResultSet = nil) or (ARowIdx < 0) or (ARowIdx >= FResultSet.GetRowCount) then
    Exit;

  ColCount := FResultSet.GetFieldCount;
  SB := TStringBuilder.Create(512);
  try
    for C := 0 to ColCount - 1 do
    begin
      if C > 0 then
        SB.Append(LineEnding);
      SB.Append(FResultSet.GetFieldName(C)).Append(': ');
      if FResultSet.IsNull(ARowIdx, C) then
        SB.Append(NULL_DISPLAY_TEXT)
      else
        SB.Append(FResultSet.GetString(ARowIdx, C));
    end;
    ShowMessage(SB.ToString);
  finally
    SB.Free;
  end;
end;

procedure TFrameDataGrid.AddNewRow;
var
  EmptyVals: TRowCellValueArray;
  Sql: string;
begin
  if not CanMutateTable then
    Exit;

  EmptyVals := nil;
  if TDlgRowEdit.ExecuteEdit(
       Self, FEngine, FSchemaName, FTableName, FTableDef,
       remInsert, EmptyVals, Sql
     ) then
  begin
    FOnExecuteDmlRequest(Self, Sql, 'Insert baris baru');
  end;
end;

procedure TFrameDataGrid.EditSelectedRow;
var
  RowIdx: Int64;
  OrigVals: TRowCellValueArray;
  Sql: string;
begin
  if (not CanMutateTable) or (FResultSet = nil) or (lvData.Selected = nil) then
    Exit;

  RowIdx := FPageOffset + lvData.Selected.Index;
  if (RowIdx < 0) or (RowIdx >= FResultSet.GetRowCount) then
    Exit;

  OrigVals := ExtractRowValues(RowIdx);
  if TDlgRowEdit.ExecuteEdit(
       Self, FEngine, FSchemaName, FTableName, FTableDef,
       remEdit, OrigVals, Sql
     ) then
  begin
    FOnExecuteDmlRequest(Self, Sql, 'Update baris');
  end;
end;

procedure TFrameDataGrid.DeleteSelectedRows;
var
  Item: TListItem;
  RowIdx: Int64;
  RowVals: TRowCellValueArray;
  DelSql: string;
  SB: TStringBuilder;
  SelCnt: Integer;
begin
  if (not CanMutateTable) or (FResultSet = nil) or (lvData.SelCount <= 0) then
    Exit;

  SelCnt := lvData.SelCount;
  if MessageDlg(
       'Hapus Baris Data',
       Format('Hapus %d baris terpilih dari tabel "%s"?', [SelCnt, FTableName]),
       mtConfirmation, [mbYes, mbNo], 0
     ) <> mrYes then
    Exit;

  SB := TStringBuilder.Create(256);
  try
    Item := lvData.GetNextItem(nil, sdAll, [lisSelected]);
    while Item <> nil do
    begin
      RowIdx := FPageOffset + Item.Index;
      if (RowIdx >= 0) and (RowIdx < FResultSet.GetRowCount) then
      begin
        RowVals := ExtractRowValues(RowIdx);
        DelSql := TDlgRowEdit.BuildDeleteSql(
          FEngine, FSchemaName, FTableName, FTableDef, RowVals
        );
        if DelSql <> '' then
        begin
          if SB.Length > 0 then
            SB.Append(LineEnding);
          SB.Append(DelSql);
        end;
      end;
      Item := lvData.GetNextItem(Item, sdAll, [lisSelected]);
    end;

    DelSql := Trim(SB.ToString);
  finally
    SB.Free;
  end;

  if DelSql = '' then
  begin
    MessageDlg('Gagal Membentuk SQL', 'Tidak dapat membentuk pernyataan DELETE untuk baris terpilih.', mtWarning, [mbOK], 0);
    Exit;
  end;

  FOnExecuteDmlRequest(Self, DelSql, Format('Hapus %d baris', [SelCnt]));
end;

function TFrameDataGrid.FormatCellDisplay(ARow: Int64; ACol: Integer): string;
var
  I, Len: SizeInt;
begin
  if FResultSet.IsNull(ARow, ACol) then
    Exit(NULL_DISPLAY_TEXT);

  Result := FResultSet.GetString(ARow, ACol);
  Len := Length(Result);
  if Len = 0 then
    Exit;

  if Len > MAX_CELL_PREVIEW then
  begin
    SetLength(Result, MAX_CELL_PREVIEW + 3);
    Result[MAX_CELL_PREVIEW + 1] := '.';
    Result[MAX_CELL_PREVIEW + 2] := '.';
    Result[MAX_CELL_PREVIEW + 3] := '.';
    Len := MAX_CELL_PREVIEW;
  end;

  // Ganti karakter kontrol baris baru agar satu baris ListView tetap rapi
  for I := 1 to Len do
    if Result[I] in [#9, #10, #13] then
      Result[I] := ' ';
end;

procedure TFrameDataGrid.ApplyCellPaintStyle(ACanvas: TCanvas; ARow: Int64;
  ACol: Integer; AIsAltRow, AIsSelected, AIsHot: Boolean); inline;
var
  IsNullCell, IsNumCell: Boolean;
begin
  ACanvas.Brush.Style := bsClear;

  IsNullCell := False;
  IsNumCell  := False;
  if (FResultSet <> nil) and (ARow >= 0) and (ARow < FResultSet.GetRowCount) and
     (ACol >= 0) and (ACol < Length(FIsNumericCol)) then
  begin
    IsNullCell := FResultSet.IsNull(ARow, ACol);
    IsNumCell  := FIsNumericCol[ACol];
  end;

  if IsNullCell then
  begin
    if AIsSelected then
      ACanvas.Font.Color := TColor(CLR_UI_TEXT_MUTED)
    else
      ACanvas.Font.Color := TColor(CLR_GRID_NULL);
    ACanvas.Font.Style := [fsItalic];
  end
  else if IsNumCell and (not AIsSelected) then
  begin
    ACanvas.Font.Color := TColor(CLR_GRID_NUMBER);
    ACanvas.Font.Style := [];
  end
  else
  begin
    ACanvas.Font.Color := TColor(CLR_UI_TEXT);
    ACanvas.Font.Style := [];
  end;
end;

procedure TFrameDataGrid.lvDataCustomDrawItem(Sender: TCustomListView;
  Item: TListItem; State: TCustomDrawState; var DefaultDraw: Boolean);
var
  LV: TListView;
  RowIdx: Int64;
  IsSelected, IsHot, IsAltRow: Boolean;
  RowRect, FullRect, TextR: TRect;
  C, ColCount, ColW, X, PadX: Integer;
  TxtStyle: TTextStyle;
  CellText: string;
begin
  DefaultDraw := False;
  if (Item = nil) or (FResultSet = nil) or (not (Sender is TListView)) then
    Exit;

  LV := TListView(Sender);
  RowIdx := FPageOffset + Item.Index;
  if (RowIdx < 0) or (RowIdx >= FResultSet.GetRowCount) then
    Exit;

  IsSelected := (cdsSelected in State) or Item.Selected;
  IsHot      := (cdsHot in State);
  IsAltRow   := (Item.Index and 1) = 1;

  RowRect  := Item.DisplayRect(drBounds);
  FullRect := RowRect;
  if FullRect.Right < LV.ClientWidth then
    FullRect.Right := LV.ClientWidth;

  // 1. Gambar latar baris penuh (tanpa lewat comctl32 Explorer text-box)
  LV.Canvas.Brush.Style := bsSolid;
  if IsSelected then
    LV.Canvas.Brush.Color := TColor(CLR_UI_SEL_BG)
  else if IsHot then
    LV.Canvas.Brush.Color := TColor($00FFF3E5)
  else if IsAltRow then
    LV.Canvas.Brush.Color := TColor(CLR_UI_ALT_ROW)
  else
    LV.Canvas.Brush.Color := TColor(CLR_UI_SURFACE);
  LV.Canvas.FillRect(FullRect);

  // Garis pemisah horizontal tipis di bawah baris
  LV.Canvas.Pen.Style := psSolid;
  LV.Canvas.Pen.Color := TColor($00EBEBEB);
  LV.Canvas.MoveTo(FullRect.Left, RowRect.Bottom - 1);
  LV.Canvas.LineTo(FullRect.Right, RowRect.Bottom - 1);

  // 2. Gambar teks setiap kolom secara transparan
  TxtStyle := Default(TTextStyle);
  TxtStyle.Layout      := tlCenter;
  TxtStyle.SingleLine  := True;
  TxtStyle.Clipping    := True;
  TxtStyle.EndEllipsis := True;
  TxtStyle.Opaque      := False;
  TxtStyle.SystemFont  := False;

  LV.Canvas.Font.Name := LV.Font.Name;
  LV.Canvas.Font.Size := LV.Font.Size;

  PadX     := LightStyle.Scale(6);
  ColCount := LV.Columns.Count;
  if ColCount > FResultSet.GetFieldCount then
    ColCount := FResultSet.GetFieldCount;

  X := RowRect.Left;
  for C := 0 to ColCount - 1 do
  begin
    ColW := LV.Columns[C].Width;

    if (X + ColW >= 0) and (X <= LV.ClientWidth) then
    begin
      ApplyCellPaintStyle(LV.Canvas, RowIdx, C, IsAltRow, IsSelected, IsHot);
      TxtStyle.Alignment := LV.Columns[C].Alignment;

      TextR := Rect(X + PadX, RowRect.Top, X + ColW - PadX, RowRect.Bottom - 1);
      if TextR.Right > TextR.Left then
      begin
        CellText := FormatCellDisplay(RowIdx, C);
        LV.Canvas.TextRect(TextR, TextR.Left, TextR.Top, CellText, TxtStyle);
      end;

      // Garis pemisah vertikal tipis antar kolom
      LV.Canvas.Pen.Color := TColor($00EBEBEB);
      LV.Canvas.MoveTo(X + ColW - 1, RowRect.Top);
      LV.Canvas.LineTo(X + ColW - 1, RowRect.Bottom);
    end;

    Inc(X, ColW);
  end;

  // Garis tepi halus untuk baris terpilih yang sedang fokus
  if IsSelected and (cdsFocused in State) then
  begin
    LV.Canvas.Brush.Style := bsClear;
    LV.Canvas.Pen.Color   := TColor($00E0A868);
    LV.Canvas.Rectangle(FullRect.Left, RowRect.Top, FullRect.Right, RowRect.Bottom);
  end;
end;

procedure TFrameDataGrid.lvDataCustomDrawSubItem(Sender: TCustomListView;
  Item: TListItem; SubItem: Integer; State: TCustomDrawState;
  var DefaultDraw: Boolean);
begin
  DefaultDraw := False;
end;

procedure TFrameDataGrid.lvDataData(Sender: TObject; Item: TListItem);
var
  RowIdx: Int64;
  ColCount, C: Integer;
begin
  if (FResultSet = nil) or (Item = nil) then
    Exit;

  RowIdx := FPageOffset + Item.Index;
  if (RowIdx < 0) or (RowIdx >= FResultSet.GetRowCount) then
    Exit;

  ColCount := FResultSet.GetFieldCount;
  if ColCount <= 0 then
    Exit;

  Item.Caption := FormatCellDisplay(RowIdx, 0);
  for C := 1 to ColCount - 1 do
    Item.SubItems.Add(FormatCellDisplay(RowIdx, C));
end;

procedure TFrameDataGrid.lvDataSelectItem(Sender: TObject; Item: TListItem;
  Selected: Boolean);
begin
  UpdateSelectionStatus;
end;

procedure TFrameDataGrid.lvDataColumnClick(Sender: TObject; Column: TListColumn);
begin
  if (FResultSet = nil) or (Column = nil) then
    Exit;

  FCustomOrderBy := '';
  if FSortColIdx = Column.Index then
    FSortDesc := not FSortDesc
  else
  begin
    FSortColIdx := Column.Index;
    FSortDesc := False;
  end;

  UpdateColumnSortCaptions;
  if Assigned(FOnQueryRequest) then
    FOnQueryRequest(Self, Trim(edtFilter.Text), GetEffectiveOrderByClause);
end;

procedure TFrameDataGrid.lvDataDblClick(Sender: TObject);
var
  RowIdx: Int64;
begin
  if (FResultSet = nil) or (lvData.Selected = nil) then
    Exit;

  RowIdx := FPageOffset + lvData.Selected.Index;
  if (RowIdx < 0) or (RowIdx >= FResultSet.GetRowCount) then
    Exit;

  if CanMutateTable then
    EditSelectedRow
  else
    ShowRowDetailsDialog(RowIdx);
end;

procedure TFrameDataGrid.lvDataKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if (Key = VK_DELETE) and (Shift = []) and CanMutateTable and (lvData.SelCount > 0) then
  begin
    Key := 0;
    DeleteSelectedRows;
  end
  else if (Key = VK_INSERT) and (Shift = []) and CanMutateTable then
  begin
    Key := 0;
    AddNewRow;
  end
  else if (Key = VK_F5) and (Shift = []) then
  begin
    Key := 0;
    btnRefreshClick(Sender);
  end;
end;

procedure TFrameDataGrid.pmGridPopup(Sender: TObject);
var
  CanEdit, HasSel: Boolean;
begin
  CanEdit := CanMutateTable;
  HasSel  := (FResultSet <> nil) and (lvData.Selected <> nil);

  miAddRow.Enabled     := CanEdit;
  miEditRow.Enabled    := CanEdit and HasSel and (lvData.SelCount = 1);
  miDeleteRow.Enabled  := CanEdit and HasSel;
  miCopyCell.Enabled   := HasSel;
  miCopyRow.Enabled    := HasSel;
  miCopyInsert.Enabled := HasSel;
  miExportCsv.Enabled  := (FResultSet <> nil) and (FResultSet.GetRowCount > 0);
end;

procedure TFrameDataGrid.btnAddRowClick(Sender: TObject);
begin
  AddNewRow;
end;

procedure TFrameDataGrid.btnEditRowClick(Sender: TObject);
begin
  EditSelectedRow;
end;

procedure TFrameDataGrid.btnDeleteRowClick(Sender: TObject);
begin
  DeleteSelectedRows;
end;

procedure TFrameDataGrid.btnFirstClick(Sender: TObject);
begin
  GoToPage(1);
end;

procedure TFrameDataGrid.btnPrevClick(Sender: TObject);
begin
  GoToPage(FCurrentPage - 1);
end;

procedure TFrameDataGrid.btnNextClick(Sender: TObject);
begin
  GoToPage(FCurrentPage + 1);
end;

procedure TFrameDataGrid.btnLastClick(Sender: TObject);
begin
  GoToPage(FTotalPages);
end;

procedure TFrameDataGrid.edtFilterKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if Key = VK_RETURN then
  begin
    Key := 0;
    btnApplyFilterClick(Sender);
  end;
end;

procedure TFrameDataGrid.btnApplyFilterClick(Sender: TObject);
var
  WhereStr, OrderStr, ErrReason: string;
begin
  WhereStr := Trim(edtFilter.Text);
  OrderStr := GetEffectiveOrderByClause;

  if not TSafetyGuard.ValidateFilterClause(WhereStr, FEngine, ErrReason) then
  begin
    MessageDlg('Filter Tidak Valid', ErrReason, mtWarning, [mbOK], 0);
    Exit;
  end;

  if not TSafetyGuard.ValidateFilterClause(OrderStr, FEngine, ErrReason) then
  begin
    MessageDlg('Urutan Tidak Valid', ErrReason, mtWarning, [mbOK], 0);
    Exit;
  end;

  if Assigned(FOnQueryRequest) then
    FOnQueryRequest(Self, WhereStr, OrderStr)
  else if Assigned(FOnRefreshRequest) then
    FOnRefreshRequest(Self);
end;

procedure TFrameDataGrid.btnClearFilterClick(Sender: TObject);
begin
  edtFilter.Text := '';
  FCustomOrderBy := '';
  FSortColIdx := -1;
  FSortDesc := False;
  UpdateColumnSortCaptions;

  FUpdatingPresets := True;
  try
    if cbFilterPresets.Items.Count > 0 then
      cbFilterPresets.ItemIndex := 0;
    btnDelPreset.Enabled := False;
  finally
    FUpdatingPresets := False;
  end;

  if Assigned(FOnQueryRequest) then
    FOnQueryRequest(Self, '', '')
  else if Assigned(FOnRefreshRequest) then
    FOnRefreshRequest(Self);
end;

procedure TFrameDataGrid.cbFilterPresetsChange(Sender: TObject);
var
  PresetIdx: Integer;
  Preset: TTableFilterPreset;
begin
  if FUpdatingPresets then
    Exit;

  PresetIdx := cbFilterPresets.ItemIndex - 1;
  btnDelPreset.Enabled := (PresetIdx >= 0) and (PresetIdx <= High(FPresets));
  if not btnDelPreset.Enabled then
    Exit;

  Preset := FPresets[PresetIdx];
  edtFilter.Text := Preset.WhereClause;
  FCustomOrderBy := Trim(Preset.OrderByClause);
  FSortColIdx := -1;
  FSortDesc := False;
  UpdateColumnSortCaptions;

  WorkspaceStore.TouchTableFilterPresetLastUsed(Preset.Id);
  btnApplyFilterClick(Sender);
end;

procedure TFrameDataGrid.btnSavePresetClick(Sender: TObject);
var
  WhereStr, OrderStr, PresetName, ErrReason: string;
  Preset: TTableFilterPreset;
begin
  if (FConnId = '') or (FTableName = '') then
    Exit;

  WhereStr := Trim(edtFilter.Text);
  OrderStr := GetEffectiveOrderByClause;

  if (WhereStr = '') and (OrderStr = '') then
  begin
    MessageDlg('Preset Filter', 'Isi kondisi WHERE atau pilih urutan kolom terlebih dahulu.', mtInformation, [mbOK], 0);
    Exit;
  end;

  if not TSafetyGuard.ValidateFilterClause(WhereStr, FEngine, ErrReason) then
  begin
    MessageDlg('Filter Tidak Valid', ErrReason, mtWarning, [mbOK], 0);
    Exit;
  end;

  if not TSafetyGuard.ValidateFilterClause(OrderStr, FEngine, ErrReason) then
  begin
    MessageDlg('Urutan Tidak Valid', ErrReason, mtWarning, [mbOK], 0);
    Exit;
  end;

  PresetName := '';
  if (cbFilterPresets.ItemIndex > 0) and (cbFilterPresets.ItemIndex - 1 <= High(FPresets)) then
    PresetName := FPresets[cbFilterPresets.ItemIndex - 1].PresetName;

  if not InputQuery('Simpan Preset Filter', 'Nama preset untuk tabel ' + FTableName + ':', PresetName) then
    Exit;

  PresetName := Trim(PresetName);
  if PresetName = '' then
    Exit;

  Preset := Default(TTableFilterPreset);
  Preset.ConnectionId  := FConnId;
  Preset.SchemaName    := FSchemaName;
  Preset.TableName     := FTableName;
  Preset.PresetName    := PresetName;
  Preset.WhereClause   := WhereStr;
  Preset.OrderByClause := OrderStr;

  if WorkspaceStore.SaveTableFilterPreset(Preset) then
  begin
    ReloadFilterPresets(Preset.Id);
    lblSelectionStatus.Caption := 'Preset filter "' + PresetName + '" disimpan.';
  end
  else
    MessageDlg('Gagal Menyimpan Preset', WorkspaceStore.LastError, mtError, [mbOK], 0);
end;

procedure TFrameDataGrid.btnDelPresetClick(Sender: TObject);
var
  PresetIdx: Integer;
  Preset: TTableFilterPreset;
begin
  PresetIdx := cbFilterPresets.ItemIndex - 1;
  if (PresetIdx < 0) or (PresetIdx > High(FPresets)) then
    Exit;

  Preset := FPresets[PresetIdx];
  if MessageDlg(
       'Hapus Preset Filter',
       Format('Hapus preset "%s"?', [Preset.PresetName]),
       mtConfirmation, [mbYes, mbNo], 0
     ) <> mrYes then
    Exit;

  if WorkspaceStore.DeleteTableFilterPreset(Preset.Id) then
  begin
    ReloadFilterPresets;
    lblSelectionStatus.Caption := 'Preset filter dihapus.';
  end;
end;

procedure TFrameDataGrid.btnRefreshClick(Sender: TObject);
begin
  if Assigned(FOnRefreshRequest) then
    FOnRefreshRequest(Self)
  else if Assigned(FOnQueryRequest) then
    FOnQueryRequest(Self, Trim(edtFilter.Text), GetEffectiveOrderByClause);
end;

procedure TFrameDataGrid.miCopyCellClick(Sender: TObject);
var
  RowIdx: Int64;
begin
  if (FResultSet = nil) or (lvData.Selected = nil) then
    Exit;

  RowIdx := FPageOffset + lvData.Selected.Index;
  if (RowIdx < 0) or (RowIdx >= FResultSet.GetRowCount) then
    Exit;

  if FResultSet.IsNull(RowIdx, 0) then
    Clipboard.AsText := ''
  else
    Clipboard.AsText := FResultSet.GetString(RowIdx, 0);
end;

procedure TFrameDataGrid.miCopyRowClick(Sender: TObject);
var
  Item: TListItem;
  RowIdx: Int64;
  C, ColCount: Integer;
  SB: TStringBuilder;
  FirstRow: Boolean;
begin
  if (FResultSet = nil) or (lvData.SelCount <= 0) then
    Exit;

  ColCount := FResultSet.GetFieldCount;
  SB := TStringBuilder.Create(1024);
  try
    FirstRow := True;
    Item := lvData.GetNextItem(nil, sdAll, [lisSelected]);
    while Item <> nil do
    begin
      RowIdx := FPageOffset + Item.Index;
      if (RowIdx >= 0) and (RowIdx < FResultSet.GetRowCount) then
      begin
        if not FirstRow then
          SB.Append(LineEnding);
        FirstRow := False;

        for C := 0 to ColCount - 1 do
        begin
          if C > 0 then
            SB.Append(#9);
          if not FResultSet.IsNull(RowIdx, C) then
            SB.Append(FResultSet.GetString(RowIdx, C));
        end;
      end;
      Item := lvData.GetNextItem(Item, sdAll, [lisSelected]);
    end;
    Clipboard.AsText := SB.ToString;
  finally
    SB.Free;
  end;
end;

procedure TFrameDataGrid.miCopyInsertClick(Sender: TObject);
var
  Dialect: IDbDialect;
  TargetRef, ColList, ValStr: string;
  Item: TListItem;
  RowIdx: Int64;
  C, ColCount: Integer;
  SB: TStringBuilder;
begin
  if (FResultSet = nil) or (lvData.SelCount <= 0) then
    Exit;

  Dialect := TDbDriverFactory.GetDialect(FEngine);
  if FTableName <> '' then
  begin
    if FSchemaName <> '' then
      TargetRef := Dialect.QuoteIdent(FSchemaName) + '.' + Dialect.QuoteIdent(FTableName)
    else
      TargetRef := Dialect.QuoteIdent(FTableName);
  end
  else
    TargetRef := Dialect.QuoteIdent('table_name');

  ColCount := FResultSet.GetFieldCount;
  ColList := '';
  for C := 0 to ColCount - 1 do
  begin
    if C > 0 then
      ColList := ColList + ', ';
    ColList := ColList + Dialect.QuoteIdent(FResultSet.GetFieldName(C));
  end;

  SB := TStringBuilder.Create(1024);
  try
    Item := lvData.GetNextItem(nil, sdAll, [lisSelected]);
    while Item <> nil do
    begin
      RowIdx := FPageOffset + Item.Index;
      if (RowIdx >= 0) and (RowIdx < FResultSet.GetRowCount) then
      begin
        SB.Append('INSERT INTO ').Append(TargetRef)
          .Append(' (').Append(ColList).Append(') VALUES (');

        for C := 0 to ColCount - 1 do
        begin
          if C > 0 then
            SB.Append(', ');

          if FResultSet.IsNull(RowIdx, C) then
            SB.Append('NULL')
          else
          begin
            ValStr := FResultSet.GetString(RowIdx, C);
            if FResultSet.GetFieldType(C) in [ftInteger, ftBigInt, ftFloat, ftDecimal] then
              SB.Append(ValStr)
            else
              SB.Append(Dialect.EscapeLiteral(ValStr));
          end;
        end;

        SB.Append(');').Append(LineEnding);
      end;
      Item := lvData.GetNextItem(Item, sdAll, [lisSelected]);
    end;
    Clipboard.AsText := SB.ToString;
  finally
    SB.Free;
  end;
end;

procedure TFrameDataGrid.btnExportCsvClick(Sender: TObject);
var
  Opts: TCsvExportOptions;
begin
  if FExportWorker <> nil then
  begin
    CancelActiveExport;
    btnExportCsv.Caption := 'Ekspor CSV...';
    lblSelectionStatus.Caption := 'Ekspor CSV dibatalkan.';
    Exit;
  end;

  if (FResultSet = nil) or (FResultSet.GetRowCount <= 0) then
    Exit;

  if FTableName <> '' then
    dlgSaveCsv.FileName := FTableName + '.csv'
  else
    dlgSaveCsv.FileName := 'query_result.csv';

  if not dlgSaveCsv.Execute then
    Exit;

  Opts := TExportCsvWorker.DefaultOptions(dlgSaveCsv.FileName);
  btnExportCsv.Caption := 'Batal Ekspor';
  lblSelectionStatus.Caption := 'Mengekspor CSV...';

  FExportWorker := TExportCsvWorker.RunFromResultSet(
    FResultSet, Opts, @OnExportCompleted, @OnExportProgress
  );
end;

procedure TFrameDataGrid.OnExportProgress(ARowsExported, ABytesWritten: Int64);
begin
  lblSelectionStatus.Caption := Format('Ekspor CSV: %s baris (%.1f KB)...', [
    FormatFloat('#,##0', ARowsExported), ABytesWritten / 1024.0
  ]);
end;

procedure TFrameDataGrid.OnExportCompleted(const AResult: TExportCsvResult);
begin
  FExportWorker := nil;
  btnExportCsv.Caption := 'Ekspor CSV...';

  if AResult.Success then
  begin
    lblSelectionStatus.Caption := Format('CSV selesai: %s baris (%.1f KB, %.0f ms)', [
      FormatFloat('#,##0', AResult.RowsExported),
      AResult.BytesWritten / 1024.0,
      AResult.ElapsedMs
    ]);
  end
  else if AResult.Cancelled then
    lblSelectionStatus.Caption := 'Ekspor CSV dibatalkan.'
  else
  begin
    lblSelectionStatus.Caption := 'Ekspor CSV gagal.';
    MessageDlg('Ekspor CSV Gagal', AResult.ErrorMessage, mtError, [mbOK], 0);
  end;
end;

end.
