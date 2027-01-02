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

procedure TDlgQueryHistory.lvHistoryCustomDrawSubItem(
  Sender: TCustomListView; Item: TListItem; SubItem: Integer;
  State: TCustomDrawState; var DefaultDraw: Boolean);
var
  Idx: Integer;
  IsSelected: Boolean;
begin
  DefaultDraw := True;
  if Item = nil then
    Exit;

  IsSelected := (cdsSelected in State) or Item.Selected;
  Sender.Canvas.Brush.Style := bsSolid;
  if IsSelected then
    Sender.Canvas.Brush.Color := TColor(CLR_UI_SEL_BG)
  else if cdsHot in State then
    Sender.Canvas.Brush.Color := TColor($00FFF3E5)
  else
    Sender.Canvas.Brush.Color := TColor(CLR_UI_SURFACE);

  Idx := Item.Index;
  if (Idx < 0) or (Idx >= Length(FItems)) then
  begin
    Sender.Canvas.Font.Color := TColor(CLR_UI_TEXT);
    Sender.Canvas.Font.Style := [];
    Exit;
  end;

  if SubItem = 1 then
  begin
    if FItems[Idx].Success then
      Sender.Canvas.Font.Color := TColor(CLR_ENV_DEV)
    else
      Sender.Canvas.Font.Color := TColor(CLR_ENV_PROD);
    Sender.Canvas.Font.Style := [fsBold];
  end
  else
  begin
    Sender.Canvas.Font.Color := TColor(CLR_UI_TEXT);
    Sender.Canvas.Font.Style := [];
  end;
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
