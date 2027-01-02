unit uFrameVisualQuery;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Math, Forms, Controls, Graphics, Dialogs, ComCtrls,
  StdCtrls, ExtCtrls, Spin, Grids, Menus,
  uDbTypes, uDbInterfaces, uDrvFactory, uVisualQueryModel;

type
  TVisualQuerySqlEvent = procedure(Sender: TObject; const ASql: string;
    AAutoRun: Boolean) of object;

  TTableListEntry = record
    SchemaName: string;
    TableName: string;
    IsView: Boolean;
  end;

  TVqDragMode = (
    vdmNone,
    vdmMoveTable,
    vdmCreateJoin
  );

  // =========================================================================
  // VISUAL QUERY DESIGNER (CANVAS GRAF TABEL/JOIN + GRID KOLOM + SQL PREVIEW)
  // =========================================================================
  TFrameVisualQuery = class(TFrame)
    btnAddTable: TButton;
    btnApplyToSql: TButton;
    btnClearDesign: TButton;
    btnFieldDown: TButton;
    btnFieldRemove: TButton;
    btnFieldUp: TButton;
    btnRemoveJoin: TButton;
    btnRunVisual: TButton;
    chkDistinct: TCheckBox;
    cmbAddTable: TComboBox;
    cmbJoinType: TComboBox;
    lblCanvasHint: TLabel;
    lblJoinType: TLabel;
    lblLimit: TLabel;
    lvJoins: TListView;
    memSqlPreview: TMemo;
    miJoinFull: TMenuItem;
    miJoinInner: TMenuItem;
    miJoinLeft: TMenuItem;
    miJoinRight: TMenuItem;
    miRemoveJoinMenu: TMenuItem;
    miRemoveTable: TMenuItem;
    miSelectAllCols: TMenuItem;
    miSepCanvas1: TMenuItem;
    miSepCanvas2: TMenuItem;
    miSetAlias: TMenuItem;
    miUnselectAllCols: TMenuItem;
    pbCanvas: TPaintBox;
    pcDesignBottom: TPageControl;
    pmCanvas: TPopupMenu;
    pnlFieldsBar: TPanel;
    pnlJoinsBar: TPanel;
    pnlToolbar: TPanel;
    sbCanvas: TScrollBox;
    seLimit: TSpinEdit;
    sgFields: TStringGrid;
    splDesign: TSplitter;
    tsColumns: TTabSheet;
    tsJoins: TTabSheet;
    tsSqlPreview: TTabSheet;
    procedure btnAddTableClick(Sender: TObject);
    procedure btnApplyToSqlClick(Sender: TObject);
    procedure btnClearDesignClick(Sender: TObject);
    procedure btnFieldDownClick(Sender: TObject);
    procedure btnFieldRemoveClick(Sender: TObject);
    procedure btnFieldUpClick(Sender: TObject);
    procedure btnRemoveJoinClick(Sender: TObject);
    procedure btnRunVisualClick(Sender: TObject);
    procedure chkDistinctChange(Sender: TObject);
    procedure cmbJoinTypeChange(Sender: TObject);
    procedure lvJoinsSelectItem(Sender: TObject; Item: TListItem;
      Selected: Boolean);
    procedure miChangeJoinTypeClick(Sender: TObject);
    procedure miRemoveTableClick(Sender: TObject);
    procedure miSelectAllColsClick(Sender: TObject);
    procedure miSetAliasClick(Sender: TObject);
    procedure miUnselectAllColsClick(Sender: TObject);
    procedure pbCanvasDblClick(Sender: TObject);
    procedure pbCanvasMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure pbCanvasMouseMove(Sender: TObject; Shift: TShiftState; X,
      Y: Integer);
    procedure pbCanvasMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure pbCanvasPaint(Sender: TObject);
    procedure pmCanvasPopup(Sender: TObject);
    procedure seLimitChange(Sender: TObject);
    procedure sgFieldsCheckboxToggled(Sender: TObject; aCol, aRow: Integer;
      aState: TCheckboxState);
    procedure sgFieldsEditingDone(Sender: TObject);
  private
    FConn: IDbConnection;
    FModel: TVisualQueryModel;
    FAvailableTables: array of TTableListEntry;
    FSyncingUi: Boolean;

    // State interaksi kanvas
    FSelectedTableId: Integer;
    FSelectedJoinId: Integer;
    FDragMode: TVqDragMode;
    FDragTableId: Integer;
    FDragColName: string;
    FDragOffsetX: Integer;
    FDragOffsetY: Integer;
    FDragStartPt: TPoint;
    FDragCurPt: TPoint;
    FLastMousePt: TPoint;

    FOnApplySql: TVisualQuerySqlEvent;

    procedure InitFieldsGrid;
    procedure OnModelChanged(Sender: TObject);
    procedure SyncFieldsGrid;
    procedure SyncJoinsList;
    procedure SyncSqlPreview;
    procedure EnsureCanvasBounds;

    // Hit-testing & geometri kanvas
    function HitTestTable(AX, AY: Integer; out ATableId: Integer;
      out AInHeader: Boolean; out AColIdx: Integer;
      out AInCheckbox: Boolean): Boolean;
    function HitTestJoin(AX, AY: Integer): Integer;
    function GetColumnAnchorPoint(ATableId: Integer; const AColName: string;
      AOnRightSide: Boolean): TPoint;
    procedure GetJoinEndpoints(const AJoin: TVqJoinLink;
      out AP1, AP2: TPoint);
    class function PointToSegmentDist(PX, PY, X1, Y1, X2, Y2: Integer): Double;
    class function ParseAggregateStr(const S: string): TVqAggregate;
    class function ParseSortStr(const S: string): TVqSortDir;
    class function SortDirToStr(ADir: TVqSortDir): string; inline;
    class function JoinShortTag(AType: TVqJoinType): string; inline;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;

    procedure AttachConnection(const AConn: IDbConnection);
    procedure RefreshTableList;
    procedure AddTableToCanvas(const ASchema, ATableName: string);
    procedure ClearDesign;
    function GetGeneratedSql: string;

    property Model: TVisualQueryModel read FModel;
    property OnApplySql: TVisualQuerySqlEvent read FOnApplySql write FOnApplySql;
  end;

implementation

{$R *.lfm}

const
  HEADER_H       = 28;
  ROW_H          = 20;
  CHECK_X1       = 8;
  CHECK_X2       = 22;

  COL_CANVAS_BG  = $00FCFBF9;
  COL_GRID_DOT   = $00E0DAD5;
  COL_NODE_BG    = clWhite;
  COL_NODE_HDR   = $00F3EFEA;
  COL_NODE_SEL   = $00D6782B; // Accent blue (BGR)
  COL_NODE_BDR   = $00CEC6BE;
  COL_TEXT_MAIN  = $0028231F;
  COL_TEXT_MUTED = $008C8278;
  COL_PK_BADGE   = $001B6ED1;
  COL_FK_BADGE   = $002E8B57;
  COL_JOIN_LINE  = $0094877A;
  COL_JOIN_SEL   = $00D6782B;

{ TFrameVisualQuery }

constructor TFrameVisualQuery.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FConn := nil;
  FAvailableTables := nil;
  FSyncingUi := False;

  FSelectedTableId := 0;
  FSelectedJoinId := 0;
  FDragMode := vdmNone;
  FDragTableId := 0;
  FDragColName := '';

  FModel := TVisualQueryModel.Create;
  FModel.OnChange := @OnModelChanged;

  InitFieldsGrid;
  pcDesignBottom.ActivePage := tsColumns;
end;

destructor TFrameVisualQuery.Destroy;
begin
  FModel.OnChange := nil;
  FreeAndNil(FModel);
  FConn := nil;
  inherited Destroy;
end;

procedure TFrameVisualQuery.InitFieldsGrid;
var
  Col: TGridColumn;
begin
  sgFields.BeginUpdate;
  try
    sgFields.Columns.Clear;

    Col := sgFields.Columns.Add;
    Col.Title.Caption := 'Kolom';
    Col.Width := 210;
    Col.ReadOnly := True;

    Col := sgFields.Columns.Add;
    Col.Title.Caption := 'Alias';
    Col.Width := 130;

    Col := sgFields.Columns.Add;
    Col.Title.Caption := 'Tampil';
    Col.Width := 56;
    Col.ButtonStyle := cbsCheckboxColumn;
    Col.ValueChecked := '1';
    Col.ValueUnchecked := '0';

    Col := sgFields.Columns.Add;
    Col.Title.Caption := 'Agregat';
    Col.Width := 96;
    Col.ButtonStyle := cbsPickList;
    Col.PickList.Add('');
    Col.PickList.Add('GROUP BY');
    Col.PickList.Add('COUNT');
    Col.PickList.Add('SUM');
    Col.PickList.Add('AVG');
    Col.PickList.Add('MIN');
    Col.PickList.Add('MAX');

    Col := sgFields.Columns.Add;
    Col.Title.Caption := 'Urut';
    Col.Width := 74;
    Col.ButtonStyle := cbsPickList;
    Col.PickList.Add('');
    Col.PickList.Add('ASC');
    Col.PickList.Add('DESC');

    Col := sgFields.Columns.Add;
    Col.Title.Caption := 'Kriteria (mis. = ''PAID'' atau > 100)';
    Col.Width := 240;

    sgFields.RowCount := 1;
  finally
    sgFields.EndUpdate;
  end;
end;

procedure TFrameVisualQuery.AttachConnection(const AConn: IDbConnection);
begin
  FConn := AConn;
  FModel.Clear;
  FSelectedTableId := 0;
  FSelectedJoinId := 0;
  RefreshTableList;
end;

procedure TFrameVisualQuery.RefreshTableList;
var
  Dialect: IDbDialect;
  Schemas, Views: TStringArray;
  Tables: TTableMetaArray;
  S, I, Count: Integer;
  LabelStr: string;
begin
  cmbAddTable.Items.BeginUpdate;
  try
    cmbAddTable.Items.Clear;
    FAvailableTables := nil;
    Count := 0;

    if (FConn = nil) or (not FConn.IsConnected) then
      Exit;

    try
      Dialect := TDbDriverFactory.GetDialect(FConn.GetEngineType);
      Schemas := Dialect.ListSchemas(FConn);

      for S := 0 to High(Schemas) do
      begin
        Tables := Dialect.ListTables(FConn, Schemas[S]);
        for I := 0 to High(Tables) do
        begin
          SetLength(FAvailableTables, Count + 1);
          FAvailableTables[Count].SchemaName := Schemas[S];
          FAvailableTables[Count].TableName  := Tables[I].Name;
          FAvailableTables[Count].IsView     := False;
          if Schemas[S] <> '' then
            LabelStr := Schemas[S] + '.' + Tables[I].Name
          else
            LabelStr := Tables[I].Name;
          cmbAddTable.Items.Add(LabelStr);
          Inc(Count);
        end;

        Views := Dialect.ListViews(FConn, Schemas[S]);
        for I := 0 to High(Views) do
        begin
          SetLength(FAvailableTables, Count + 1);
          FAvailableTables[Count].SchemaName := Schemas[S];
          FAvailableTables[Count].TableName  := Views[I];
          FAvailableTables[Count].IsView     := True;
          if Schemas[S] <> '' then
            LabelStr := Schemas[S] + '.' + Views[I] + ' (view)'
          else
            LabelStr := Views[I] + ' (view)';
          cmbAddTable.Items.Add(LabelStr);
          Inc(Count);
        end;
      end;

      if cmbAddTable.Items.Count > 0 then
        cmbAddTable.ItemIndex := 0;
    except
      // Abaikan jika metadata schema gagal diambil sementara
    end;
  finally
    cmbAddTable.Items.EndUpdate;
  end;
end;

procedure TFrameVisualQuery.AddTableToCanvas(const ASchema, ATableName: string);
var
  Dialect: IDbDialect;
  TableDef: TTableDef;
  Count, PosX, PosY, NewId: Integer;
begin
  if (FConn = nil) or (not FConn.IsConnected) or (Trim(ATableName) = '') then
    Exit;

  try
    Dialect := TDbDriverFactory.GetDialect(FConn.GetEngineType);
    TableDef := Dialect.DescribeTable(FConn, Trim(ASchema), Trim(ATableName));

    Count := Length(FModel.Tables);
    PosX := 24 + ((Count mod 4) * 236);
    PosY := 24 + ((Count div 4) * 230);

    NewId := FModel.AddTableFromDef(TableDef, PosX, PosY, True);
    FSelectedTableId := NewId;
    FSelectedJoinId := 0;
    EnsureCanvasBounds;
    pbCanvas.Invalidate;
  except
    on E: Exception do
      MessageDlg('Gagal Menambah Tabel', E.Message, mtError, [mbOK], 0);
  end;
end;

procedure TFrameVisualQuery.ClearDesign;
begin
  FSelectedTableId := 0;
  FSelectedJoinId := 0;
  FSyncingUi := True;
  try
    chkDistinct.Checked := False;
    seLimit.Value := 0;
  finally
    FSyncingUi := False;
  end;
  FModel.Clear;
end;

function TFrameVisualQuery.GetGeneratedSql: string;
var
  Eng: TDbEngineType;
begin
  if FConn <> nil then
    Eng := FConn.GetEngineType
  else
    Eng := deSQLite;
  Result := FModel.GenerateSQL(Eng);
end;

procedure TFrameVisualQuery.OnModelChanged(Sender: TObject);
begin
  SyncFieldsGrid;
  SyncJoinsList;
  SyncSqlPreview;
  pbCanvas.Invalidate;
end;

procedure TFrameVisualQuery.SyncFieldsGrid;
var
  I, Row: Integer;
  F: TVqSelectField;
  TNode: PVqTableNode;
  ColLabel: string;
begin
  FSyncingUi := True;
  sgFields.BeginUpdate;
  try
    sgFields.RowCount := Length(FModel.Fields) + 1;
    for I := 0 to High(FModel.Fields) do
    begin
      Row := I + 1;
      F := FModel.Fields[I];
      TNode := FModel.GetTablePtr(F.TableId);
      if TNode <> nil then
      begin
        if TNode^.Alias <> '' then
          ColLabel := TNode^.Alias + '.' + F.ColumnName
        else
          ColLabel := TNode^.TableName + '.' + F.ColumnName;
      end
      else
        ColLabel := F.ColumnName;

      sgFields.Cells[0, Row] := ColLabel;
      sgFields.Cells[1, Row] := F.Alias;
      if F.Output then
        sgFields.Cells[2, Row] := '1'
      else
        sgFields.Cells[2, Row] := '0';
      sgFields.Cells[3, Row] := TVisualQueryModel.AggregateToStr(F.Aggregate);
      sgFields.Cells[4, Row] := SortDirToStr(F.SortDir);
      sgFields.Cells[5, Row] := F.Criteria;
    end;
  finally
    sgFields.EndUpdate;
    FSyncingUi := False;
  end;
end;

procedure TFrameVisualQuery.SyncJoinsList;
var
  I: Integer;
  J: TVqJoinLink;
  LT, RT: PVqTableNode;
  Item: TListItem;
begin
  FSyncingUi := True;
  lvJoins.BeginUpdate;
  try
    lvJoins.Items.Clear;
    for I := 0 to High(FModel.Joins) do
    begin
      J := FModel.Joins[I];
      LT := FModel.GetTablePtr(J.LeftTableId);
      RT := FModel.GetTablePtr(J.RightTableId);

      Item := lvJoins.Items.Add;
      Item.Data := Pointer(PtrInt(J.Id));
      if LT <> nil then
        Item.Caption := LT^.TableName
      else
        Item.Caption := '?';
      Item.SubItems.Add(J.LeftColumn);
      Item.SubItems.Add(TVisualQueryModel.JoinTypeToSql(J.JoinType));
      if RT <> nil then
        Item.SubItems.Add(RT^.TableName)
      else
        Item.SubItems.Add('?');
      Item.SubItems.Add(J.RightColumn);

      if J.Id = FSelectedJoinId then
        Item.Selected := True;
    end;
  finally
    lvJoins.EndUpdate;
    FSyncingUi := False;
  end;
end;

procedure TFrameVisualQuery.SyncSqlPreview;
begin
  memSqlPreview.Text := GetGeneratedSql;
end;

procedure TFrameVisualQuery.EnsureCanvasBounds;
var
  I, MaxX, MaxY: Integer;
begin
  MaxX := 1400;
  MaxY := 900;
  for I := 0 to High(FModel.Tables) do
  begin
    if FModel.Tables[I].Left + FModel.Tables[I].Width + 120 > MaxX then
      MaxX := FModel.Tables[I].Left + FModel.Tables[I].Width + 120;
    if FModel.Tables[I].Top + FModel.Tables[I].Height + 120 > MaxY then
      MaxY := FModel.Tables[I].Top + FModel.Tables[I].Height + 120;
  end;
  if pbCanvas.Width <> MaxX then
    pbCanvas.Width := MaxX;
  if pbCanvas.Height <> MaxY then
    pbCanvas.Height := MaxY;
end;

class function TFrameVisualQuery.PointToSegmentDist(PX, PY, X1, Y1, X2,
  Y2: Integer): Double;
var
  DX, DY, LenSq, T, ProjX, ProjY: Double;
begin
  DX := X2 - X1;
  DY := Y2 - Y1;
  LenSq := (DX * DX) + (DY * DY);
  if LenSq < 1e-6 then
    Exit(Hypot(PX - X1, PY - Y1));

  T := (((PX - X1) * DX) + ((PY - Y1) * DY)) / LenSq;
  if T < 0.0 then T := 0.0
  else if T > 1.0 then T := 1.0;

  ProjX := X1 + (T * DX);
  ProjY := Y1 + (T * DY);
  Result := Hypot(PX - ProjX, PY - ProjY);
end;

function TFrameVisualQuery.HitTestTable(AX, AY: Integer; out ATableId: Integer;
  out AInHeader: Boolean; out AColIdx: Integer; out AInCheckbox: Boolean): Boolean;
var
  I, RelY, Idx: Integer;
  T: TVqTableNode;
begin
  Result := False;
  ATableId := 0;
  AInHeader := False;
  AColIdx := -1;
  AInCheckbox := False;

  // Iterasi mundur agar tabel yang paling depan (terakhir digambar) diprioritaskan
  for I := High(FModel.Tables) downto 0 do
  begin
    T := FModel.Tables[I];
    if (AX >= T.Left) and (AX <= T.Left + T.Width) and
       (AY >= T.Top) and (AY <= T.Top + T.Height) then
    begin
      Result := True;
      ATableId := T.Id;
      RelY := AY - T.Top;
      if RelY <= HEADER_H then
        AInHeader := True
      else
      begin
        Idx := (RelY - HEADER_H - 4) div ROW_H;
        if (Idx >= 0) and (Idx <= High(T.Columns)) then
        begin
          AColIdx := Idx;
          AInCheckbox := (AX >= T.Left + CHECK_X1 - 2) and (AX <= T.Left + CHECK_X2 + 2);
        end;
      end;
      Exit;
    end;
  end;
end;

function TFrameVisualQuery.GetColumnAnchorPoint(ATableId: Integer;
  const AColName: string; AOnRightSide: Boolean): TPoint;
var
  T: PVqTableNode;
  I, RowY: Integer;
begin
  Result := Point(0, 0);
  T := FModel.GetTablePtr(ATableId);
  if T = nil then
    Exit;

  RowY := T^.Top + (HEADER_H div 2);
  for I := 0 to High(T^.Columns) do
    if SameText(T^.Columns[I].Name, AColName) then
    begin
      RowY := T^.Top + HEADER_H + 4 + (I * ROW_H) + (ROW_H div 2);
      if RowY > T^.Top + T^.Height - 8 then
        RowY := T^.Top + T^.Height - 8;
      Break;
    end;

  if AOnRightSide then
    Result := Point(T^.Left + T^.Width, RowY)
  else
    Result := Point(T^.Left, RowY);
end;

procedure TFrameVisualQuery.GetJoinEndpoints(const AJoin: TVqJoinLink;
  out AP1, AP2: TPoint);
var
  LT, RT: PVqTableNode;
  LeftIsWest: Boolean;
begin
  LT := FModel.GetTablePtr(AJoin.LeftTableId);
  RT := FModel.GetTablePtr(AJoin.RightTableId);
  if (LT = nil) or (RT = nil) then
  begin
    AP1 := Point(0, 0);
    AP2 := Point(0, 0);
    Exit;
  end;

  LeftIsWest := (LT^.Left + (LT^.Width div 2)) <= (RT^.Left + (RT^.Width div 2));
  AP1 := GetColumnAnchorPoint(AJoin.LeftTableId, AJoin.LeftColumn, LeftIsWest);
  AP2 := GetColumnAnchorPoint(AJoin.RightTableId, AJoin.RightColumn, not LeftIsWest);
end;

function TFrameVisualQuery.HitTestJoin(AX, AY: Integer): Integer;
var
  I: Integer;
  P1, P2: TPoint;
begin
  Result := 0;
  for I := 0 to High(FModel.Joins) do
  begin
    GetJoinEndpoints(FModel.Joins[I], P1, P2);
    if PointToSegmentDist(AX, AY, P1.X, P1.Y, P2.X, P2.Y) <= 7.0 then
      Exit(FModel.Joins[I].Id);
  end;
end;

class function TFrameVisualQuery.JoinShortTag(AType: TVqJoinType): string; inline;
begin
  case AType of
    vqjInner: Result := 'INNER';
    vqjLeft:  Result := 'LEFT';
    vqjRight: Result := 'RIGHT';
    vqjFull:  Result := 'FULL';
    vqjCross: Result := 'CROSS';
  else
    Result := 'JOIN';
  end;
end;

procedure TFrameVisualQuery.pbCanvasPaint(Sender: TObject);
var
  C: TCanvas;
  X, Y, I, J, RowY, MaxVisibleY, MidX, MidY, TagW: Integer;
  T: TVqTableNode;
  P1, P2: TPoint;
  TitleText, ColText, TypeText, TagStr: string;
  BoxRect, CheckRect, TagRect: TRect;
begin
  C := pbCanvas.Canvas;

  // 1. Latar belakang kanvas & titik grid halus
  C.Brush.Style := bsSolid;
  C.Brush.Color := COL_CANVAS_BG;
  C.FillRect(pbCanvas.ClientRect);

  Y := 20;
  while Y < pbCanvas.Height do
  begin
    X := 20;
    while X < pbCanvas.Width do
    begin
      C.Pixels[X, Y] := COL_GRID_DOT;
      Inc(X, 20);
    end;
    Inc(Y, 20);
  end;

  // 2. Gambar semua garis relasi JOIN
  for I := 0 to High(FModel.Joins) do
  begin
    GetJoinEndpoints(FModel.Joins[I], P1, P2);
    if FModel.Joins[I].Id = FSelectedJoinId then
    begin
      C.Pen.Color := COL_JOIN_SEL;
      C.Pen.Width := 2;
    end
    else
    begin
      C.Pen.Color := COL_JOIN_LINE;
      C.Pen.Width := 1;
    end;

    // Garis penghubung 3 segmen (stub -> diagonal -> stub)
    MidX := (P1.X + P2.X) div 2;
    MidY := (P1.Y + P2.Y) div 2;
    C.MoveTo(P1.X, P1.Y);
    C.LineTo(MidX, P1.Y);
    C.LineTo(MidX, P2.Y);
    C.LineTo(P2.X, P2.Y);

    // Titik jangkar kecil di ujung garis
    C.Brush.Color := C.Pen.Color;
    C.Ellipse(P1.X - 3, P1.Y - 3, P1.X + 4, P1.Y + 4);
    C.Ellipse(P2.X - 3, P2.Y - 3, P2.X + 4, P2.Y + 4);

    // Badge tipe JOIN di titik tengah
    TagStr := JoinShortTag(FModel.Joins[I].JoinType);
    C.Font.Name := 'Segoe UI';
    C.Font.Height := -10;
    C.Font.Style := [fsBold];
    TagW := C.TextWidth(TagStr) + 10;
    TagRect := Rect(MidX - (TagW div 2), MidY - 8, MidX + (TagW div 2), MidY + 8);
    C.Brush.Color := clWhite;
    C.Rectangle(TagRect);
    C.Font.Color := C.Pen.Color;
    C.Brush.Style := bsClear;
    C.TextOut(TagRect.Left + 5, TagRect.Top + 1, TagStr);
    C.Brush.Style := bsSolid;
  end;

  // 3. Garis rubber-band saat user menarik kolom untuk membuat JOIN baru
  if FDragMode = vdmCreateJoin then
  begin
    C.Pen.Color := COL_NODE_SEL;
    C.Pen.Width := 2;
    C.Pen.Style := psDash;
    C.MoveTo(FDragStartPt.X, FDragStartPt.Y);
    C.LineTo(FDragCurPt.X, FDragCurPt.Y);
    C.Pen.Style := psSolid;
  end;

  // 4. Gambar setiap node tabel
  for I := 0 to High(FModel.Tables) do
  begin
    T := FModel.Tables[I];
    BoxRect := Rect(T.Left, T.Top, T.Left + T.Width, T.Top + T.Height);

    // Badan kotak tabel
    C.Brush.Color := COL_NODE_BG;
    if T.Id = FSelectedTableId then
    begin
      C.Pen.Color := COL_NODE_SEL;
      C.Pen.Width := 2;
    end
    else
    begin
      C.Pen.Color := COL_NODE_BDR;
      C.Pen.Width := 1;
    end;
    C.Rectangle(BoxRect);

    // Header kotak tabel
    C.Brush.Color := COL_NODE_HDR;
    C.FillRect(Rect(T.Left + 1, T.Top + 1, T.Left + T.Width - 1, T.Top + HEADER_H));
    C.Pen.Color := COL_NODE_BDR;
    C.Pen.Width := 1;
    C.MoveTo(T.Left + 1, T.Top + HEADER_H);
    C.LineTo(T.Left + T.Width - 1, T.Top + HEADER_H);

    // Judul tabel (+ alias bila ada)
    TitleText := T.TableName;
    if T.Alias <> '' then
      TitleText := TitleText + ' (' + T.Alias + ')';
    C.Font.Name := 'Segoe UI';
    C.Font.Height := -12;
    C.Font.Style := [fsBold];
    C.Font.Color := COL_TEXT_MAIN;
    C.Brush.Style := bsClear;
    C.TextRect(
      Rect(T.Left + 8, T.Top + 5, T.Left + T.Width - 8, T.Top + HEADER_H - 2),
      T.Left + 8, T.Top + 6, TitleText
    );

    // Daftar kolom
    C.Font.Height := -11;
    MaxVisibleY := T.Top + T.Height - ROW_H;
    for J := 0 to High(T.Columns) do
    begin
      RowY := T.Top + HEADER_H + 4 + (J * ROW_H);
      if RowY > MaxVisibleY then
        Break;

      // Checkbox
      CheckRect := Rect(T.Left + CHECK_X1, RowY + 3, T.Left + CHECK_X2 - 2, RowY + 15);
      C.Brush.Style := bsSolid;
      C.Brush.Color := clWhite;
      C.Pen.Color := COL_NODE_BDR;
      C.Rectangle(CheckRect);
      if T.Columns[J].Selected then
      begin
        C.Pen.Color := COL_NODE_SEL;
        C.Pen.Width := 2;
        C.MoveTo(CheckRect.Left + 2, CheckRect.Top + 6);
        C.LineTo(CheckRect.Left + 5, CheckRect.Bottom - 3);
        C.LineTo(CheckRect.Right - 2, CheckRect.Top + 2);
        C.Pen.Width := 1;
      end;

      // Nama kolom (PK tebal, FK hijau)
      ColText := T.Columns[J].Name;
      if T.Columns[J].IsPrimaryKey then
      begin
        C.Font.Style := [fsBold];
        C.Font.Color := COL_PK_BADGE;
      end
      else if T.Columns[J].IsForeignKey then
      begin
        C.Font.Style := [];
        C.Font.Color := COL_FK_BADGE;
      end
      else
      begin
        C.Font.Style := [];
        C.Font.Color := COL_TEXT_MAIN;
      end;

      C.Brush.Style := bsClear;
      C.TextRect(
        Rect(T.Left + CHECK_X2 + 4, RowY + 1, T.Left + T.Width - 52, RowY + ROW_H),
        T.Left + CHECK_X2 + 4, RowY + 2, ColText
      );

      // Tipe data ringkas di kanan
      TypeText := T.Columns[J].RawType;
      if Length(TypeText) > 9 then
        TypeText := Copy(TypeText, 1, 8) + '..';
      C.Font.Style := [];
      C.Font.Color := COL_TEXT_MUTED;
      C.TextOut(T.Left + T.Width - C.TextWidth(TypeText) - 6, RowY + 2, TypeText);
    end;
    C.Brush.Style := bsSolid;
  end;
end;

procedure TFrameVisualQuery.pbCanvasMouseDown(Sender: TObject;
  Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var
  TableId, ColIdx, JoinId: Integer;
  InHeader, InCheckbox: Boolean;
  T: PVqTableNode;
begin
  FLastMousePt := Point(X, Y);

  if HitTestTable(X, Y, TableId, InHeader, ColIdx, InCheckbox) then
  begin
    FSelectedTableId := TableId;
    FSelectedJoinId := 0;
    T := FModel.GetTablePtr(TableId);

    if Button = mbLeft then
    begin
      if InHeader and (T <> nil) then
      begin
        FDragMode := vdmMoveTable;
        FDragTableId := TableId;
        FDragOffsetX := X - T^.Left;
        FDragOffsetY := Y - T^.Top;
      end
      else if (ColIdx >= 0) and (T <> nil) then
      begin
        if InCheckbox then
        begin
          FModel.SetColumnSelected(
            TableId,
            T^.Columns[ColIdx].Name,
            not T^.Columns[ColIdx].Selected
          );
        end
        else
        begin
          // Mulai drag untuk membuat relasi JOIN antar kolom
          FDragMode := vdmCreateJoin;
          FDragTableId := TableId;
          FDragColName := T^.Columns[ColIdx].Name;
          FDragStartPt := Point(X, Y);
          FDragCurPt := Point(X, Y);
        end;
      end;
    end;

    pbCanvas.Invalidate;
    Exit;
  end;

  JoinId := HitTestJoin(X, Y);
  if JoinId > 0 then
  begin
    FSelectedJoinId := JoinId;
    FSelectedTableId := 0;
    SyncJoinsList;
    pbCanvas.Invalidate;
    Exit;
  end;

  FSelectedTableId := 0;
  FSelectedJoinId := 0;
  pbCanvas.Invalidate;
end;

procedure TFrameVisualQuery.pbCanvasMouseMove(Sender: TObject;
  Shift: TShiftState; X, Y: Integer);
begin
  FLastMousePt := Point(X, Y);

  case FDragMode of
    vdmMoveTable:
      begin
        FModel.MoveTable(FDragTableId, X - FDragOffsetX, Y - FDragOffsetY);
        EnsureCanvasBounds;
        pbCanvas.Invalidate;
      end;
    vdmCreateJoin:
      begin
        FDragCurPt := Point(X, Y);
        pbCanvas.Invalidate;
      end;
  end;
end;

procedure TFrameVisualQuery.pbCanvasMouseUp(Sender: TObject;
  Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var
  TargetTableId, ColIdx, NewJoinId: Integer;
  InHeader, InCheckbox: Boolean;
  TargetNode: PVqTableNode;
begin
  if (FDragMode = vdmCreateJoin) and (Button = mbLeft) then
  begin
    if HitTestTable(X, Y, TargetTableId, InHeader, ColIdx, InCheckbox) and
       (TargetTableId <> FDragTableId) and (ColIdx >= 0) then
    begin
      TargetNode := FModel.GetTablePtr(TargetTableId);
      if TargetNode <> nil then
      begin
        NewJoinId := FModel.AddJoin(
          FDragTableId, FDragColName,
          TargetTableId, TargetNode^.Columns[ColIdx].Name,
          vqjInner
        );
        if NewJoinId > 0 then
        begin
          FSelectedJoinId := NewJoinId;
          FSelectedTableId := 0;
        end;
      end;
    end;
  end;

  FDragMode := vdmNone;
  FDragTableId := 0;
  FDragColName := '';
  pbCanvas.Invalidate;
end;

procedure TFrameVisualQuery.pbCanvasDblClick(Sender: TObject);
var
  TableId, ColIdx, JoinId, JIdx: Integer;
  InHeader, InCheckbox: Boolean;
  NextType: TVqJoinType;
begin
  if HitTestTable(FLastMousePt.X, FLastMousePt.Y, TableId, InHeader, ColIdx, InCheckbox) then
  begin
    FSelectedTableId := TableId;
    if InHeader then
      miSetAliasClick(Sender);
    Exit;
  end;

  JoinId := HitTestJoin(FLastMousePt.X, FLastMousePt.Y);
  if JoinId > 0 then
  begin
    JIdx := FModel.FindJoinIndex(JoinId);
    if JIdx >= 0 then
    begin
      case FModel.Joins[JIdx].JoinType of
        vqjInner: NextType := vqjLeft;
        vqjLeft:  NextType := vqjRight;
        vqjRight: NextType := vqjFull;
      else
        NextType := vqjInner;
      end;
      FModel.UpdateJoinType(JoinId, NextType);
    end;
  end;
end;

procedure TFrameVisualQuery.pmCanvasPopup(Sender: TObject);
var
  HasTable, HasJoin: Boolean;
begin
  HasTable := (FSelectedTableId > 0);
  HasJoin  := (FSelectedJoinId > 0);

  miSelectAllCols.Visible   := HasTable;
  miUnselectAllCols.Visible := HasTable;
  miSetAlias.Visible        := HasTable;
  miSepCanvas1.Visible      := HasTable;
  miRemoveTable.Visible     := HasTable;

  miSepCanvas2.Visible      := HasTable and HasJoin;
  miJoinInner.Visible       := HasJoin;
  miJoinLeft.Visible        := HasJoin;
  miJoinRight.Visible       := HasJoin;
  miJoinFull.Visible        := HasJoin;
  miRemoveJoinMenu.Visible  := HasJoin;
end;

procedure TFrameVisualQuery.btnAddTableClick(Sender: TObject);
var
  Idx: Integer;
begin
  Idx := cmbAddTable.ItemIndex;
  if (Idx < 0) or (Idx > High(FAvailableTables)) then
    Exit;
  AddTableToCanvas(FAvailableTables[Idx].SchemaName, FAvailableTables[Idx].TableName);
end;

procedure TFrameVisualQuery.chkDistinctChange(Sender: TObject);
begin
  if not FSyncingUi then
    FModel.Distinct := chkDistinct.Checked;
end;

procedure TFrameVisualQuery.seLimitChange(Sender: TObject);
begin
  if not FSyncingUi then
    FModel.LimitRows := seLimit.Value;
end;

procedure TFrameVisualQuery.btnClearDesignClick(Sender: TObject);
begin
  ClearDesign;
end;

procedure TFrameVisualQuery.btnApplyToSqlClick(Sender: TObject);
var
  Sql: string;
begin
  Sql := GetGeneratedSql;
  if (Sql <> '') and Assigned(FOnApplySql) then
    FOnApplySql(Self, Sql, False);
end;

procedure TFrameVisualQuery.btnRunVisualClick(Sender: TObject);
var
  Sql: string;
begin
  Sql := GetGeneratedSql;
  if (Sql <> '') and Assigned(FOnApplySql) then
    FOnApplySql(Self, Sql, True);
end;

procedure TFrameVisualQuery.miSelectAllColsClick(Sender: TObject);
begin
  if FSelectedTableId > 0 then
    FModel.SelectAllColumns(FSelectedTableId, True);
end;

procedure TFrameVisualQuery.miUnselectAllColsClick(Sender: TObject);
begin
  if FSelectedTableId > 0 then
    FModel.SelectAllColumns(FSelectedTableId, False);
end;

procedure TFrameVisualQuery.miSetAliasClick(Sender: TObject);
var
  T: PVqTableNode;
  AliasStr: string;
begin
  if FSelectedTableId <= 0 then
    Exit;
  T := FModel.GetTablePtr(FSelectedTableId);
  if T = nil then
    Exit;

  AliasStr := T^.Alias;
  if InputQuery('Alias Tabel', 'Masukkan alias untuk "' + T^.TableName + '":', AliasStr) then
    FModel.SetTableAlias(FSelectedTableId, AliasStr);
end;

procedure TFrameVisualQuery.miRemoveTableClick(Sender: TObject);
begin
  if FSelectedTableId > 0 then
  begin
    FModel.RemoveTable(FSelectedTableId);
    FSelectedTableId := 0;
  end;
end;

procedure TFrameVisualQuery.miChangeJoinTypeClick(Sender: TObject);
var
  TagVal: Integer;
begin
  if (FSelectedJoinId <= 0) or (not (Sender is TMenuItem)) then
    Exit;
  TagVal := TMenuItem(Sender).Tag;
  if (TagVal >= Ord(Low(TVqJoinType))) and (TagVal <= Ord(High(TVqJoinType))) then
    FModel.UpdateJoinType(FSelectedJoinId, TVqJoinType(TagVal));
end;

procedure TFrameVisualQuery.lvJoinsSelectItem(Sender: TObject; Item: TListItem;
  Selected: Boolean);
var
  JoinId, JIdx: Integer;
begin
  if FSyncingUi or (not Selected) or (Item = nil) then
    Exit;

  JoinId := Integer(PtrInt(Item.Data));
  FSelectedJoinId := JoinId;
  FSelectedTableId := 0;

  JIdx := FModel.FindJoinIndex(JoinId);
  if JIdx >= 0 then
  begin
    FSyncingUi := True;
    try
      cmbJoinType.ItemIndex := Ord(FModel.Joins[JIdx].JoinType);
    finally
      FSyncingUi := False;
    end;
  end;
  pbCanvas.Invalidate;
end;

procedure TFrameVisualQuery.cmbJoinTypeChange(Sender: TObject);
begin
  if FSyncingUi or (FSelectedJoinId <= 0) or (cmbJoinType.ItemIndex < 0) then
    Exit;
  FModel.UpdateJoinType(FSelectedJoinId, TVqJoinType(cmbJoinType.ItemIndex));
end;

procedure TFrameVisualQuery.btnRemoveJoinClick(Sender: TObject);
begin
  if FSelectedJoinId > 0 then
  begin
    FModel.RemoveJoin(FSelectedJoinId);
    FSelectedJoinId := 0;
  end;
end;

class function TFrameVisualQuery.ParseAggregateStr(const S: string): TVqAggregate;
var
  U: string;
begin
  U := UpperCase(Trim(S));
  if U = 'GROUP BY' then Result := vqaGroupBy
  else if U = 'COUNT' then Result := vqaCount
  else if U = 'SUM' then Result := vqaSum
  else if U = 'AVG' then Result := vqaAvg
  else if U = 'MIN' then Result := vqaMin
  else if U = 'MAX' then Result := vqaMax
  else Result := vqaNone;
end;

class function TFrameVisualQuery.ParseSortStr(const S: string): TVqSortDir;
var
  U: string;
begin
  U := UpperCase(Trim(S));
  if U = 'ASC' then Result := vqsAsc
  else if U = 'DESC' then Result := vqsDesc
  else Result := vqsNone;
end;

class function TFrameVisualQuery.SortDirToStr(ADir: TVqSortDir): string; inline;
begin
  case ADir of
    vqsAsc:  Result := 'ASC';
    vqsDesc: Result := 'DESC';
  else
    Result := '';
  end;
end;

procedure TFrameVisualQuery.sgFieldsCheckboxToggled(Sender: TObject; aCol,
  aRow: Integer; aState: TCheckboxState);
var
  Idx: Integer;
  F: TVqSelectField;
begin
  if FSyncingUi or (aCol <> 2) then
    Exit;

  Idx := aRow - 1;
  if (Idx < 0) or (Idx > High(FModel.Fields)) then
    Exit;

  F := FModel.Fields[Idx];
  FModel.UpdateSelectField(
    F.Id, F.Alias, F.Aggregate, F.SortDir, F.SortOrder,
    (aState = cbChecked), F.Criteria
  );
end;

procedure TFrameVisualQuery.sgFieldsEditingDone(Sender: TObject);
var
  Row, Idx: Integer;
  F: TVqSelectField;
  OutFlag: Boolean;
begin
  if FSyncingUi then
    Exit;

  Row := sgFields.Row;
  Idx := Row - 1;
  if (Idx < 0) or (Idx > High(FModel.Fields)) then
    Exit;

  F := FModel.Fields[Idx];
  OutFlag := (sgFields.Cells[2, Row] = '1');
  FModel.UpdateSelectField(
    F.Id,
    sgFields.Cells[1, Row],
    ParseAggregateStr(sgFields.Cells[3, Row]),
    ParseSortStr(sgFields.Cells[4, Row]),
    Idx + 1,
    OutFlag,
    sgFields.Cells[5, Row]
  );
end;

procedure TFrameVisualQuery.btnFieldUpClick(Sender: TObject);
var
  Idx: Integer;
begin
  Idx := sgFields.Row - 1;
  if Idx > 0 then
  begin
    FModel.MoveSelectField(Idx, Idx - 1);
    sgFields.Row := Idx;
  end;
end;

procedure TFrameVisualQuery.btnFieldDownClick(Sender: TObject);
var
  Idx: Integer;
begin
  Idx := sgFields.Row - 1;
  if (Idx >= 0) and (Idx < High(FModel.Fields)) then
  begin
    FModel.MoveSelectField(Idx, Idx + 1);
    sgFields.Row := Idx + 2;
  end;
end;

procedure TFrameVisualQuery.btnFieldRemoveClick(Sender: TObject);
var
  Idx: Integer;
begin
  Idx := sgFields.Row - 1;
  if (Idx >= 0) and (Idx <= High(FModel.Fields)) then
    FModel.RemoveSelectField(FModel.Fields[Idx].Id);
end;

end.
