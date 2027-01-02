unit uDlgQueryHistory;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, Dialogs, ComCtrls, StdCtrls,
  ExtCtrls, Clipbrd, LCLType,
  uAppConstants, uDbTypes, uWorkspaceStore, uWin32LightStyle;

type
  // =========================================================================
  // DIALOG RIWAYAT KUERI SQL (VIRTUAL LISTVIEW + FILTER + SALIN KE EDITOR)
  // =========================================================================
  TDlgQueryHistory = class(TForm)
    btnClearAll: TButton;
    btnClose: TButton;
    btnCopySql: TButton;
    btnDeleteItem: TButton;
    btnInsert: TButton;
    btnRefresh: TButton;
    cbConnFilter: TComboBox;
    cbStatusFilter: TComboBox;
    edtSearch: TEdit;
    lblCount: TLabel;
    lblPreviewInfo: TLabel;
    lvHistory: TListView;
    memSqlPreview: TMemo;
    pnlBottom: TPanel;
    pnlPreview: TPanel;
    pnlTop: TPanel;
    splPreview: TSplitter;
    procedure btnClearAllClick(Sender: TObject);
    procedure btnCopySqlClick(Sender: TObject);
    procedure btnDeleteItemClick(Sender: TObject);
    procedure btnInsertClick(Sender: TObject);
    procedure btnRefreshClick(Sender: TObject);
    procedure edtSearchChange(Sender: TObject);
    procedure edtSearchKeyDown(Sender: TObject; var Key: Word;
      Shift: TShiftState);
    procedure FilterChanged(Sender: TObject);
    procedure FormCreate(Sender: TObject);
    procedure FormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure FormShow(Sender: TObject);
    procedure lvHistoryCustomDrawSubItem(Sender: TCustomListView;
      Item: TListItem; SubItem: Integer; State: TCustomDrawState;
      var DefaultDraw: Boolean);
    procedure lvHistoryData(Sender: TObject; Item: TListItem);
    procedure lvHistoryDblClick(Sender: TObject);
    procedure lvHistoryKeyDown(Sender: TObject; var Key: Word;
      Shift: TShiftState);
    procedure lvHistorySelectItem(Sender: TObject; Item: TListItem;
      Selected: Boolean);
  private
    FConnIds: TStringArray;
    FItems: TQueryHistoryArray;
    FSelectedSql: string;
    FDefaultConnId: string;
    FLoadingFilters: Boolean;
    FThemeApplied: Boolean;

    procedure lvHistoryCustomDrawItem(Sender: TCustomListView;
      Item: TListItem; State: TCustomDrawState; var DefaultDraw: Boolean);
    procedure PopulateConnFilter(const ADefaultConnId: string);
    function GetSelectedConnFilter: string; inline;
    function GetSelectedStatusFilter: Integer; inline;
    function GetSelectedIndex: Integer; inline;
    procedure ReloadHistory;
    procedure UpdatePreview;
    class function MakeSingleLinePreview(const ASql: string;
      AMaxLen: Integer = 160): string;
  public
    class function ExecuteSelectSql(AOwner: TComponent;
      const ADefaultConnId: string; out ASqlText: string): Boolean;
  end;

implementation

{$R *.lfm}

{ TDlgQueryHistory }

class function TDlgQueryHistory.ExecuteSelectSql(AOwner: TComponent;
  const ADefaultConnId: string; out ASqlText: string): Boolean;
var
  Dlg: TDlgQueryHistory;
begin
  Result := False;
  ASqlText := '';

  Dlg := TDlgQueryHistory.Create(AOwner);
  try
    Dlg.FDefaultConnId := Trim(ADefaultConnId);
    if Dlg.ShowModal = mrOK then
    begin
      ASqlText := Dlg.FSelectedSql;
      Result := (Trim(ASqlText) <> '');
    end;
  finally
    Dlg.Free;
  end;
end;

procedure TDlgQueryHistory.FormCreate(Sender: TObject);
begin
  FConnIds := nil;
  FItems := nil;
  FSelectedSql := '';
  FDefaultConnId := '';
  FLoadingFilters := False;
  FThemeApplied := False;
  Caption := 'Riwayat Kueri SQL - ' + APP_NAME;
  lvHistory.OnCustomDrawItem := @lvHistoryCustomDrawItem;
end;

procedure TDlgQueryHistory.FormShow(Sender: TObject);
begin
  if not FThemeApplied then
  begin
    LightStyle.ApplyWindowChrome(Handle);
    if lvHistory.HandleAllocated then
      LightStyle.StyleListView(lvHistory.Handle, True);
    FThemeApplied := True;
  end;

  PopulateConnFilter(FDefaultConnId);
  ReloadHistory;
  edtSearch.SetFocus;
end;

procedure TDlgQueryHistory.FormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if (Key = VK_ESCAPE) and (Shift = []) then
  begin
    Key := 0;
    ModalResult := mrCancel;
  end
  else if (Key = VK_F5) and (Shift = []) then
  begin
    Key := 0;
    ReloadHistory;
  end;
end;

procedure TDlgQueryHistory.PopulateConnFilter(const ADefaultConnId: string);
var
  Profiles: TConnProfileArray;
  I, TargetIdx: Integer;
begin
  FLoadingFilters := True;
  try
    cbConnFilter.Items.BeginUpdate;
    try
      cbConnFilter.Items.Clear;
      Profiles := WorkspaceStore.ListConnections;
      SetLength(FConnIds, Length(Profiles) + 1);

      cbConnFilter.Items.Add('Semua Koneksi');
      FConnIds[0] := '';
      TargetIdx := 0;

      for I := 0 to High(Profiles) do
      begin
        cbConnFilter.Items.Add(Format('%s (%s)', [
          Profiles[I].Name, DbEngineToStr(Profiles[I].Engine)
        ]));
        FConnIds[I + 1] := Profiles[I].Id;
        if (ADefaultConnId <> '') and SameText(Profiles[I].Id, ADefaultConnId) then
          TargetIdx := I + 1;
      end;

      cbConnFilter.ItemIndex := TargetIdx;
    finally
      cbConnFilter.Items.EndUpdate;
    end;
  finally
    FLoadingFilters := False;
  end;
end;

function TDlgQueryHistory.GetSelectedConnFilter: string; inline;
var
  Idx: Integer;
begin
  Idx := cbConnFilter.ItemIndex;
  if (Idx >= 0) and (Idx < Length(FConnIds)) then
    Result := FConnIds[Idx]
  else
    Result := '';
end;

function TDlgQueryHistory.GetSelectedStatusFilter: Integer; inline;
begin
  case cbStatusFilter.ItemIndex of
    1: Result := 1;  // Sukses
    2: Result := 0;  // Gagal
  else
    Result := -1;    // Semua
  end;
end;

function TDlgQueryHistory.GetSelectedIndex: Integer; inline;
begin
  if (lvHistory.Selected <> nil) and
     (lvHistory.Selected.Index >= 0) and
     (lvHistory.Selected.Index < Length(FItems)) then
    Result := lvHistory.Selected.Index
  else
    Result := -1;
end;

class function TDlgQueryHistory.MakeSingleLinePreview(const ASql: string;
  AMaxLen: Integer): string;
var
  I, Len, OutLen: SizeInt;
  Ch: AnsiChar;
  PrevSpace: Boolean;
begin
  Len := Length(ASql);
  if Len = 0 then
    Exit('');

  SetLength(Result, Len);
  OutLen := 0;
  PrevSpace := True;

  for I := 1 to Len do
  begin
    Ch := ASql[I];
    if Ch in [' ', #9, #10, #13] then
    begin
      if not PrevSpace then
      begin
        Inc(OutLen);
        Result[OutLen] := ' ';
        PrevSpace := True;
      end;
    end
    else
    begin
      Inc(OutLen);
      Result[OutLen] := Ch;
      PrevSpace := False;
    end;

    if OutLen >= AMaxLen then
      Break;
  end;

  if (OutLen > 0) and (Result[OutLen] = ' ') then
    Dec(OutLen);

  SetLength(Result, OutLen);
  if (I < Len) and (OutLen > 0) then
    Result := Result + '...';
end;

procedure TDlgQueryHistory.ReloadHistory;
begin
  FItems := WorkspaceStore.ListQueryHistory(
    GetSelectedConnFilter,
    MAX_QUERY_HISTORY_ITEMS,
    Trim(edtSearch.Text),
    GetSelectedStatusFilter
  );

  lvHistory.BeginUpdate;
  try
    lvHistory.ClearSelection;
    lvHistory.Items.Count := Length(FItems);
    if Length(FItems) > 0 then
    begin
      lvHistory.Items[0].Selected := True;
      lvHistory.Items[0].Focused := True;
      lvHistory.Items[0].MakeVisible(False);
    end;
  finally
    lvHistory.EndUpdate;
  end;
  lvHistory.Invalidate;

  lblCount.Caption := Format('%d entri riwayat', [Length(FItems)]);
  btnClearAll.Enabled := (Length(FItems) > 0);
  UpdatePreview;
end;

procedure TDlgQueryHistory.UpdatePreview;
var
  Idx: Integer;
  Item: TQueryHistoryItem;
begin
  Idx := GetSelectedIndex;
  if Idx < 0 then
  begin
    lblPreviewInfo.Caption := 'Pratinjau SQL (pilih item di atas)';
    memSqlPreview.Clear;
    btnInsert.Enabled     := False;
    btnCopySql.Enabled    := False;
    btnDeleteItem.Enabled := False;
    Exit;
  end;

  Item := FItems[Idx];
  if Item.Success then
    lblPreviewInfo.Caption := Format('%s | DB: %s | %.2f ms | %s baris | OK', [
      Item.ExecutedAt, Item.DatabaseName, Item.ElapsedMs,
      FormatFloat('#,##0', Item.AffectedRows)
    ])
  else
    lblPreviewInfo.Caption := Format('%s | DB: %s | %.2f ms | GAGAL: %s', [
      Item.ExecutedAt, Item.DatabaseName, Item.ElapsedMs, Item.ErrorMessage
    ]);

  memSqlPreview.Text    := Item.SqlText;
  btnInsert.Enabled     := True;
  btnCopySql.Enabled    := True;
  btnDeleteItem.Enabled := True;
end;

procedure TDlgQueryHistory.lvHistoryData(Sender: TObject; Item: TListItem);
var
  Idx: Integer;
begin
  if Item = nil then
    Exit;
  Idx := Item.Index;
  if (Idx < 0) or (Idx >= Length(FItems)) then
    Exit;

  Item.Caption := FItems[Idx].ExecutedAt;
  if FItems[Idx].Success then
    Item.SubItems.Add('OK')
  else
    Item.SubItems.Add('GAGAL');
  Item.SubItems.Add(FItems[Idx].DatabaseName);
  Item.SubItems.Add(Format('%.2f ms', [FItems[Idx].ElapsedMs]));
  Item.SubItems.Add(FormatFloat('#,##0', FItems[Idx].AffectedRows));
  Item.SubItems.Add(MakeSingleLinePreview(FItems[Idx].SqlText));
end;

procedure TDlgQueryHistory.lvHistoryCustomDrawItem(Sender: TCustomListView;
  Item: TListItem; State: TCustomDrawState; var DefaultDraw: Boolean);
var
  LV: TListView;
  Idx, C, ColCount, ColW, X, PadX: Integer;
  IsSelected, IsHot, IsAltRow: Boolean;
  RowRect, FullRect, TextR: TRect;
  TxtStyle: TTextStyle;
  CellText: string;
begin
  DefaultDraw := False;
  if (Item = nil) or (not (Sender is TListView)) then
    Exit;

  LV         := TListView(Sender);
  Idx        := Item.Index;
  IsSelected := (cdsSelected in State) or Item.Selected;
  IsHot      := (cdsHot in State);
  IsAltRow   := (Idx and 1) = 1;

  RowRect  := Item.DisplayRect(drBounds);
  FullRect := RowRect;
  if FullRect.Right < LV.ClientWidth then
    FullRect.Right := LV.ClientWidth;

  // 1. Gambar latar baris penuh (menghindari kotak hitam comctl32 tema Explorer)
  LV.Canvas.Brush.Style := bsSolid;
  if IsSelected then
    LV.Canvas.Brush.Color := TColor(CLR_UI_SEL_BG)
  else if IsHot then
    LV.Canvas.Brush.Color := TColor($00FFF3E5) // Hover biru sangat muda (#E5F3FF)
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
  X        := RowRect.Left;

  for C := 0 to ColCount - 1 do
  begin
    ColW := LV.Columns[C].Width;

    if (X + ColW >= 0) and (X <= LV.ClientWidth) then
    begin
      LV.Canvas.Brush.Style := bsClear;

      if (Idx >= 0) and (Idx < Length(FItems)) then
      begin
        case C of
          0: CellText := FItems[Idx].ExecutedAt;
          1:
            if FItems[Idx].Success then
              CellText := 'OK'
            else
              CellText := 'GAGAL';
          2: CellText := FItems[Idx].DatabaseName;
          3: CellText := Format('%.2f ms', [FItems[Idx].ElapsedMs]);
          4: CellText := FormatFloat('#,##0', FItems[Idx].AffectedRows);
          5: CellText := MakeSingleLinePreview(FItems[Idx].SqlText);
        else
          CellText := '';
        end;
      end
      else
        CellText := '';

      // Kolom Status (indeks 1): warna hijau untuk sukses, merah untuk gagal
      if (C = 1) and (Idx >= 0) and (Idx < Length(FItems)) then
      begin
        if FItems[Idx].Success then
          LV.Canvas.Font.Color := TColor(CLR_ENV_DEV)
        else
          LV.Canvas.Font.Color := TColor(CLR_ENV_PROD);
        LV.Canvas.Font.Style := [fsBold];
      end
      else
      begin
        LV.Canvas.Font.Color := TColor(CLR_UI_TEXT);
        LV.Canvas.Font.Style := [];
      end;

      TxtStyle.Alignment := LV.Columns[C].Alignment;
      TextR := Rect(X + PadX, RowRect.Top, X + ColW - PadX, RowRect.Bottom - 1);
      if TextR.Right > TextR.Left then
        LV.Canvas.TextRect(TextR, TextR.Left, TextR.Top, CellText, TxtStyle);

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

procedure TDlgQueryHistory.lvHistoryCustomDrawSubItem(
  Sender: TCustomListView; Item: TListItem; SubItem: Integer;
  State: TCustomDrawState; var DefaultDraw: Boolean);
begin
  // Seluruh baris sudah digambar oleh lvHistoryCustomDrawItem
  DefaultDraw := False;
end;

procedure TDlgQueryHistory.lvHistorySelectItem(Sender: TObject;
  Item: TListItem; Selected: Boolean);
begin
  if Selected then
    UpdatePreview;
end;

procedure TDlgQueryHistory.lvHistoryDblClick(Sender: TObject);
begin
  btnInsertClick(Sender);
end;

procedure TDlgQueryHistory.lvHistoryKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if (Key = VK_DELETE) and (Shift = []) then
  begin
    Key := 0;
    btnDeleteItemClick(Sender);
  end
  else if (Key = Ord('C')) and (Shift = [ssCtrl]) then
  begin
    Key := 0;
    btnCopySqlClick(Sender);
  end;
end;

procedure TDlgQueryHistory.FilterChanged(Sender: TObject);
begin
  if not FLoadingFilters then
    ReloadHistory;
end;

procedure TDlgQueryHistory.edtSearchChange(Sender: TObject);
begin
  if not FLoadingFilters then
    ReloadHistory;
end;

procedure TDlgQueryHistory.edtSearchKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if Key = VK_RETURN then
  begin
    Key := 0;
    ReloadHistory;
  end;
end;

procedure TDlgQueryHistory.btnRefreshClick(Sender: TObject);
begin
  ReloadHistory;
end;

procedure TDlgQueryHistory.btnCopySqlClick(Sender: TObject);
var
  Idx: Integer;
begin
  Idx := GetSelectedIndex;
  if Idx < 0 then
    Exit;
  Clipboard.AsText := FItems[Idx].SqlText;
end;

procedure TDlgQueryHistory.btnInsertClick(Sender: TObject);
var
  Idx: Integer;
begin
  Idx := GetSelectedIndex;
  if Idx < 0 then
    Exit;
  FSelectedSql := FItems[Idx].SqlText;
  ModalResult := mrOK;
end;

procedure TDlgQueryHistory.btnDeleteItemClick(Sender: TObject);
var
  Idx: Integer;
begin
  Idx := GetSelectedIndex;
  if Idx < 0 then
    Exit;

  if WorkspaceStore.DeleteQueryHistoryItem(FItems[Idx].Id) then
    ReloadHistory;
end;

procedure TDlgQueryHistory.btnClearAllClick(Sender: TObject);
var
  ConnId, Msg: string;
begin
  ConnId := GetSelectedConnFilter;
  if ConnId = '' then
    Msg := 'Hapus SEMUA riwayat kueri dari seluruh koneksi?'
  else
    Msg := Format('Hapus semua riwayat kueri untuk "%s"?', [cbConnFilter.Text]);

  if MessageDlg('Bersihkan Riwayat', Msg, mtConfirmation, [mbYes, mbNo], 0) <> mrYes then
    Exit;

  if WorkspaceStore.ClearQueryHistory(ConnId) then
    ReloadHistory;
end;

end.
