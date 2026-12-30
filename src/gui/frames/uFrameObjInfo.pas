unit uFrameObjInfo;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, ComCtrls, StdCtrls, ExtCtrls,
  Clipbrd,
  uDbTypes, uDbInterfaces, uDrvFactory, uWin32LightStyle;

type
  // =========================================================================
  // PANEL INSPEKTOR METADATA OBJEK (RINGKASAN, KOLOM, INDEKS/FK, & DDL)
  // =========================================================================
  TFrameObjInfo = class(TFrame)
    btnCopyDdl: TButton;
    btnRefreshInfo: TButton;
    lblObjName: TLabel;
    lblObjSubtitle: TLabel;
    lvColumns: TListView;
    lvIndexes: TListView;
    lvSummary: TListView;
    memDdl: TMemo;
    pcObjInfo: TPageControl;
    pnlDdlBar: TPanel;
    pnlHeader: TPanel;
    tsColumns: TTabSheet;
    tsDdl: TTabSheet;
    tsIndexes: TTabSheet;
    tsSummary: TTabSheet;
    procedure btnCopyDdlClick(Sender: TObject);
    procedure btnRefreshInfoClick(Sender: TObject);
  private
    FConn: IDbConnection;
    FSchema: string;
    FObjName: string;
    FTableDef: TTableDef;
    FHasObject: Boolean;
    FThemeApplied: Boolean;

    procedure AddSummaryRow(const AProp, AVal: string); inline;
    procedure PopulateSummary(const AMeta: TTableMeta;
      AColCount, AIdxCount, AFkCount: Integer);
    procedure PopulateColumns(const ACols: TColumnMetaArray);
    procedure PopulateIndexesAndFks(const AIndexes: TIndexMetaArray;
      const AFks: TForeignKeyMetaArray);
    class function FormatByteSize(ABytes: Int64): string;
    class function JoinStrArray(const AArr: TStringArray;
      const ASep: string = ', '): string;
  public
    constructor Create(AOwner: TComponent); override;

    procedure ApplyLightTheme;
    procedure ClearInfo;
    procedure ShowConnectionInfo(const AConn: IDbConnection);
    procedure ShowObject(const AConn: IDbConnection;
      const ASchema, AObjName: string);
    procedure RefreshCurrent;

    property CurrentSchema: string read FSchema;
    property CurrentObjectName: string read FObjName;
    property HasObject: Boolean read FHasObject;
  end;

implementation

{$R *.lfm}

{ TFrameObjInfo }

constructor TFrameObjInfo.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FConn := nil;
  FSchema := '';
  FObjName := '';
  FHasObject := False;
  FThemeApplied := False;
  pcObjInfo.ActivePage := tsSummary;
end;

procedure TFrameObjInfo.ApplyLightTheme;
begin
  if FThemeApplied then
    Exit;

  if lvSummary.HandleAllocated then
    LightStyle.StyleListView(lvSummary.Handle, True);
  if lvColumns.HandleAllocated then
    LightStyle.StyleListView(lvColumns.Handle, True);
  if lvIndexes.HandleAllocated then
    LightStyle.StyleListView(lvIndexes.Handle, True);

  FThemeApplied :=
    lvSummary.HandleAllocated and
    lvColumns.HandleAllocated and
    lvIndexes.HandleAllocated;
end;

class function TFrameObjInfo.FormatByteSize(ABytes: Int64): string;
const
  KB = 1024.0;
  MB = KB * 1024.0;
  GB = MB * 1024.0;
begin
  if ABytes < 0 then
    Exit('-');
  if ABytes < 1024 then
    Result := IntToStr(ABytes) + ' B'
  else if ABytes < 1048576 then
    Result := Format('%.1f KB', [ABytes / KB])
  else if ABytes < 1073741824 then
    Result := Format('%.2f MB', [ABytes / MB])
  else
    Result := Format('%.2f GB', [ABytes / GB]);
end;

class function TFrameObjInfo.JoinStrArray(const AArr: TStringArray;
  const ASep: string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(AArr) do
  begin
    if I > 0 then
      Result := Result + ASep;
    Result := Result + AArr[I];
  end;
end;

procedure TFrameObjInfo.AddSummaryRow(const AProp, AVal: string); inline;
var
  Item: TListItem;
begin
  Item := lvSummary.Items.Add;
  Item.Caption := AProp;
  if AVal <> '' then
    Item.SubItems.Add(AVal)
  else
    Item.SubItems.Add('-');
end;

procedure TFrameObjInfo.ClearInfo;
begin
  FConn := nil;
  FSchema := '';
  FObjName := '';
  FTableDef := Default(TTableDef);
  FHasObject := False;

  lblObjName.Caption := 'Informasi Objek';
  lblObjSubtitle.Caption := 'Pilih tabel atau view pada Object Explorer';
  btnRefreshInfo.Enabled := False;
  btnCopyDdl.Enabled := False;

  lvSummary.BeginUpdate;
  try
    lvSummary.Items.Clear;
  finally
    lvSummary.EndUpdate;
  end;

  lvColumns.BeginUpdate;
  try
    lvColumns.Items.Clear;
  finally
    lvColumns.EndUpdate;
  end;

  lvIndexes.BeginUpdate;
  try
    lvIndexes.Items.Clear;
  finally
    lvIndexes.EndUpdate;
  end;

  memDdl.Clear;
end;

procedure TFrameObjInfo.ShowConnectionInfo(const AConn: IDbConnection);
var
  Prof: TConnProfile;
begin
  ApplyLightTheme;
  ClearInfo;
  if AConn = nil then
    Exit;

  FConn := AConn;
  Prof := AConn.GetProfile;

  lblObjName.Caption := Prof.Name;
  lblObjSubtitle.Caption := Format('%s (%s)', [
    DbEngineToStr(Prof.Engine), DbEnvToStr(Prof.EnvType)
  ]);

  lvSummary.BeginUpdate;
  try
    AddSummaryRow('Status', BoolToStr(AConn.IsConnected, 'Terhubung', 'Terputus'));
    AddSummaryRow('Engine', DbEngineToStr(Prof.Engine));
    AddSummaryRow('Versi Server', AConn.GetServerVersion);
    AddSummaryRow('Host / File', Prof.Host);
    if Prof.Port > 0 then
      AddSummaryRow('Port', IntToStr(Prof.Port));
    AddSummaryRow('Database Aktif', AConn.GetCurrentDatabase);
    if Trim(Prof.Schema) <> '' then
      AddSummaryRow('Schema', Prof.Schema);
    if Trim(Prof.Username) <> '' then
      AddSummaryRow('Username', Prof.Username);
    AddSummaryRow('SSL/TLS', BoolToStr(Prof.UseSSL, 'Aktif (' + Prof.SSLMode + ')', 'Nonaktif'));
    AddSummaryRow('SSH Tunnel', BoolToStr(Prof.Ssh.Enabled, Prof.Ssh.Host + ':' + IntToStr(Prof.Ssh.Port), 'Nonaktif'));
    if Trim(Prof.Notes) <> '' then
      AddSummaryRow('Catatan', Prof.Notes);
  finally
    lvSummary.EndUpdate;
  end;

  pcObjInfo.ActivePage := tsSummary;
end;

procedure TFrameObjInfo.PopulateSummary(const AMeta: TTableMeta;
  AColCount, AIdxCount, AFkCount: Integer);
begin
  lvSummary.BeginUpdate;
  try
    lvSummary.Items.Clear;
    AddSummaryRow('Nama Objek', AMeta.Name);
    if AMeta.IsView then
      AddSummaryRow('Jenis', 'View')
    else
      AddSummaryRow('Jenis', 'Tabel');
    AddSummaryRow('Schema', AMeta.Schema);
    AddSummaryRow('Engine', AMeta.Engine);
    if Trim(AMeta.Owner) <> '' then
      AddSummaryRow('Owner', AMeta.Owner);
    if Trim(AMeta.Tablespace) <> '' then
      AddSummaryRow('Tablespace', AMeta.Tablespace);
    if Trim(AMeta.PrimaryKey) <> '' then
      AddSummaryRow('Primary Key', AMeta.PrimaryKey);
    if AMeta.EstRows >= 0 then
      AddSummaryRow('Estimasi Baris', FormatFloat('#,##0', AMeta.EstRows))
    else
      AddSummaryRow('Estimasi Baris', '-');
    AddSummaryRow('Ukuran Data', FormatByteSize(AMeta.TableSizeBytes));
    AddSummaryRow('Ukuran Indeks', FormatByteSize(AMeta.IndexSizeBytes));
    AddSummaryRow('Jumlah Kolom', IntToStr(AColCount));
    if not AMeta.IsView then
    begin
      AddSummaryRow('Jumlah Indeks', IntToStr(AIdxCount));
      AddSummaryRow('Foreign Keys', IntToStr(AFkCount));
    end;
    if Trim(AMeta.Comment) <> '' then
      AddSummaryRow('Komentar', AMeta.Comment);
  finally
    lvSummary.EndUpdate;
  end;
end;

procedure TFrameObjInfo.PopulateColumns(const ACols: TColumnMetaArray);
var
  I: Integer;
  Item: TListItem;
  KeyFlag: string;
begin
  lvColumns.BeginUpdate;
  try
    lvColumns.Items.Clear;
    for I := 0 to High(ACols) do
    begin
      Item := lvColumns.Items.Add;
      Item.Caption := ACols[I].Name;
      Item.SubItems.Add(ACols[I].RawTypeName);
      if ACols[I].IsNullable then
        Item.SubItems.Add('YES')
      else
        Item.SubItems.Add('NO');

      KeyFlag := '';
      if ACols[I].IsPrimaryKey then
        KeyFlag := 'PK';
      if ACols[I].IsAutoIncrement then
      begin
        if KeyFlag <> '' then
          KeyFlag := KeyFlag + '+AI'
        else
          KeyFlag := 'AI';
      end;
      Item.SubItems.Add(KeyFlag);
      Item.SubItems.Add(ACols[I].DefaultValue);
    end;
  finally
    lvColumns.EndUpdate;
  end;
end;

procedure TFrameObjInfo.PopulateIndexesAndFks(const AIndexes: TIndexMetaArray;
  const AFks: TForeignKeyMetaArray);
var
  I: Integer;
  Item: TListItem;
  KindStr, DetailStr, RefTarget: string;
begin
  lvIndexes.BeginUpdate;
  try
    lvIndexes.Items.Clear;

    for I := 0 to High(AIndexes) do
    begin
      Item := lvIndexes.Items.Add;
      Item.Caption := AIndexes[I].Name;
      if AIndexes[I].IsPrimary then
        KindStr := 'PRIMARY'
      else if AIndexes[I].IsUnique then
        KindStr := 'UNIQUE'
      else
        KindStr := 'INDEX';
      Item.SubItems.Add(KindStr);

      DetailStr := '(' + JoinStrArray(AIndexes[I].Columns) + ')';
      if Trim(AIndexes[I].IndexType) <> '' then
        DetailStr := AIndexes[I].IndexType + ' ' + DetailStr;
      Item.SubItems.Add(DetailStr);
    end;

    for I := 0 to High(AFks) do
    begin
      Item := lvIndexes.Items.Add;
      Item.Caption := AFks[I].Name;
      Item.SubItems.Add('FK');

      if Trim(AFks[I].RefSchema) <> '' then
        RefTarget := AFks[I].RefSchema + '.' + AFks[I].RefTable
      else
        RefTarget := AFks[I].RefTable;

      DetailStr := Format('(%s) -> %s(%s)', [
        JoinStrArray(AFks[I].Columns),
        RefTarget,
        JoinStrArray(AFks[I].RefColumns)
      ]);
      Item.SubItems.Add(DetailStr);
    end;
  finally
    lvIndexes.EndUpdate;
  end;
end;

procedure TFrameObjInfo.ShowObject(const AConn: IDbConnection;
  const ASchema, AObjName: string);
var
  Dialect: IDbDialect;
  DdlText, ObjKindStr: string;
begin
  ApplyLightTheme;

  if (AConn = nil) or (not AConn.IsConnected) or (Trim(AObjName) = '') then
  begin
    ClearInfo;
    Exit;
  end;

  FConn      := AConn;
  FSchema    := Trim(ASchema);
  FObjName   := Trim(AObjName);
  FHasObject := True;
  btnRefreshInfo.Enabled := True;

  lblObjName.Caption := FObjName;
  lblObjSubtitle.Caption := 'Memuat metadata...';

  try
    Dialect := TDbDriverFactory.GetDialect(AConn.GetEngineType);
    FTableDef := Dialect.DescribeTable(AConn, FSchema, FObjName);

    if FTableDef.Meta.IsView then
      ObjKindStr := 'View'
    else
      ObjKindStr := 'Tabel';

    if FTableDef.Meta.Schema <> '' then
      lblObjSubtitle.Caption := Format('%s | %s.%s', [
        ObjKindStr, FTableDef.Meta.Schema, FTableDef.Meta.Name
      ])
    else
      lblObjSubtitle.Caption := Format('%s | %s', [ObjKindStr, FTableDef.Meta.Name]);

    PopulateSummary(
      FTableDef.Meta,
      Length(FTableDef.Columns),
      Length(FTableDef.Indexes),
      Length(FTableDef.ForeignKeys)
    );
    PopulateColumns(FTableDef.Columns);
    PopulateIndexesAndFks(FTableDef.Indexes, FTableDef.ForeignKeys);

    if not FTableDef.Meta.IsView then
      DdlText := Dialect.GenerateCreateTableDDL(FTableDef)
    else
      DdlText := Format('-- View: %s.%s', [FTableDef.Meta.Schema, FTableDef.Meta.Name]);

    memDdl.Text := DdlText;
    btnCopyDdl.Enabled := (Trim(DdlText) <> '');
  except
    on E: Exception do
    begin
      lblObjSubtitle.Caption := 'Gagal memuat metadata';
      memDdl.Text := '-- Error: ' + E.Message;
      btnCopyDdl.Enabled := False;
    end;
  end;
end;

procedure TFrameObjInfo.RefreshCurrent;
begin
  if FHasObject and (FConn <> nil) and FConn.IsConnected and (FObjName <> '') then
    ShowObject(FConn, FSchema, FObjName)
  else if FConn <> nil then
    ShowConnectionInfo(FConn);
end;

procedure TFrameObjInfo.btnRefreshInfoClick(Sender: TObject);
begin
  RefreshCurrent;
end;

procedure TFrameObjInfo.btnCopyDdlClick(Sender: TObject);
begin
  if Trim(memDdl.Text) <> '' then
    Clipboard.AsText := memDdl.Text;
end;

end.
