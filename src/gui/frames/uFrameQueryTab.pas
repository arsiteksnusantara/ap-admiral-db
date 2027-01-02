unit uFrameQueryTab;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, Dialogs, ComCtrls, StdCtrls,
  ExtCtrls, Menus, LCLType,
  SynEdit, SynEditTypes, SynHighlighterSQL, SynCompletion,
  uAppConstants, uAppConfig, uDbTypes, uDbInterfaces, uDrvFactory,
  uSchemaCache, uSafetyGuard, uDlgProdConfirm, uDlgQueryHistory, uQueryWorker,
  uFrameDataGrid, uFrameVisualQuery, uWin32LightStyle;

type
  TQueryTabStatusEvent = procedure(Sender: TObject; const AStatusText: string) of object;

  // =========================================================================
  // TAB EDITOR KUERI SQL & HASIL (SYNEDIT + AUTOCOMPLETE + ROW CRUD + VISUAL)
  // =========================================================================
  TFrameQueryTab = class(TFrame)
    btnBeginTx: TButton;
    btnCancel: TButton;
    btnCommitTx: TButton;
    btnExplain: TButton;
    btnFormat: TButton;
    btnHistory: TButton;
    btnOpenSql: TButton;
    btnRollbackTx: TButton;
    btnRun: TButton;
    btnRunScript: TButton;
    btnSaveSql: TButton;
    btnVisualDesign: TButton;
    dlgOpenSql: TOpenDialog;
    dlgSaveSql: TSaveDialog;
    lblExecState: TLabel;
    memMessages: TMemo;
    pcResult: TPageControl;
    pnlEditor: TPanel;
    pnlToolbar: TPanel;
    splEditor: TSplitter;
    tsGrid: TTabSheet;
    tsMessages: TTabSheet;
    procedure btnBeginTxClick(Sender: TObject);
    procedure btnCancelClick(Sender: TObject);
    procedure btnCommitTxClick(Sender: TObject);
    procedure btnExplainClick(Sender: TObject);
    procedure btnFormatClick(Sender: TObject);
    procedure btnHistoryClick(Sender: TObject);
    procedure btnOpenSqlClick(Sender: TObject);
    procedure btnRollbackTxClick(Sender: TObject);
    procedure btnRunClick(Sender: TObject);
    procedure btnRunScriptClick(Sender: TObject);
    procedure btnSaveSqlClick(Sender: TObject);
    procedure btnVisualDesignClick(Sender: TObject);
    procedure pnlToolbarResize(Sender: TObject);
  private
    FSynEdit: TSynEdit;
    FSynSql: TSynSQLSyn;
    FCompletion: TSynCompletion;
    FConn: IDbConnection;
    FDataGrid: TFrameDataGrid;
    FVisualQuery: TFrameVisualQuery;
    FVisualMode: Boolean;
    FExtraResultTabs: array of TTabSheet;
    FExtraGrids: array of TFrameDataGrid;
    FActiveWorker: TQueryWorker;
    FCurrentFilePath: string;
    FBrowseSchema: string;
    FBrowseTable: string;
    FLastBrowseWhere: string;
    FLastBrowseOrderBy: string;
    FPendingReloadAfterDml: Boolean;
    FPendingDmlLabel: string;
    FIsBusy: Boolean;
    FExecBaseLine: Integer;
    FErrorStartLine: Integer;
    FErrorEndLine: Integer;
    FOnStatusChange: TQueryTabStatusEvent;

    procedure InitSqlEditor;
    procedure EnsureVisualQueryCreated;
    procedure OnVisualApplySql(Sender: TObject; const ASql: string;
      AAutoRun: Boolean);
    procedure UpdateSqlHighlighterDialect;
    procedure ClearErrorHighlight;
    procedure HighlightErrorLines(AStartLine, AEndLine: Integer);
    procedure SynSqlKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure SynSqlChange(Sender: TObject);
    procedure SynSqlSpecialLineColors(Sender: TObject; Line: Integer;
      var Special: Boolean; var FG, BG: TColor);
    procedure OnCompletionExecute(Sender: TObject);
    procedure OnCodeCompletion(var Value: string; SourceValue: string;
      var SourceStart, SourceEnd: TPoint; KeyChar: TUTF8Char;
      Shift: TShiftState);

    procedure ExtractCompletionContext(out AQualifier, APrefix: string);
    function ResolveTableAlias(const AAlias: string): string;
    procedure EnsureTableColumnsCached(const ATableName: string);
    procedure LoadBrowseTableContext;
    procedure ReloadBrowseQuery;
    class function FieldTypeToLabel(AType: TDbFieldType): string; inline;
    class function QuoteQualifiedTable(const ADialect: IDbDialect;
      const ASchema, ATable: string): string; inline;

    function GetActiveSql(out ABaseLine: Integer): string;
    procedure SetBusyState(ABusy: Boolean);
    procedure UpdateTxButtons;
    procedure UpdateExecStateLayout;
    procedure ClearExtraResultTabs;
    procedure BindQueryResultSets(const AResult: TQueryWorkResult);
    procedure AppendLog(const AText: string);
    procedure NotifyStatus(const AText: string);
    procedure ExecuteSqlInternal(const ASql: string; AMode: TQueryWorkMode;
      ARecordHistory: Boolean = True; ABaseLine: Integer = 1);
    procedure OnQueryCompleted(const AResult: TQueryWorkResult);
    procedure OnGridQueryRequest(Sender: TObject; const AWhereClause,
      AOrderByClause: string);
    procedure OnGridRefreshRequest(Sender: TObject);
    procedure OnGridExecuteDmlRequest(Sender: TObject; const ASql,
      AActionLabel: string);
    class function FormatSqlText(const ASql: string;
      AUppercaseKeywords: Boolean): string;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;

    procedure ApplyEditorConfig;
    procedure AttachConnection(const AConn: IDbConnection);
    procedure SetSqlText(const ASql: string; AAutoRun: Boolean = False);
    procedure BrowseTable(const ASchema, ATable: string);
    procedure RefreshTableContext(AReloadData: Boolean = True);
    procedure SetVisualMode(AEnabled: Boolean);
    procedure OpenVisualDesignWithTable(const ASchema, ATable: string);
    procedure RunCurrentSql;
    procedure RunCurrentScript;
    procedure CancelRunningQuery;
    procedure OpenQueryHistory;

    property Connection: IDbConnection read FConn;
    property DataGrid: TFrameDataGrid read FDataGrid;
    property VisualQuery: TFrameVisualQuery read FVisualQuery;
    property VisualMode: Boolean read FVisualMode;
    property CurrentFilePath: string read FCurrentFilePath;
    property BrowseSchema: string read FBrowseSchema;
    property BrowseTableName: string read FBrowseTable;
    property IsBusy: Boolean read FIsBusy;
    property OnStatusChange: TQueryTabStatusEvent read FOnStatusChange write FOnStatusChange;
  end;

implementation

{$R *.lfm}

const
  // Palet warna SQL Editor (TSynEdit + TSynSQLSyn Light Theme, format COLORREF $00BBGGRR)
  CLR_SYN_GUTTER_BG = $00F8F6F5; // Latar gutter nomor baris         (#F5F6F8)
  CLR_SYN_GUTTER_FG = $00998C80; // Teks nomor baris                 (#808C99)
  CLR_SYN_LINE_BG   = $00FDF7F2; // Sorotan baris kursor aktif       (#F2F7FD)
  CLR_SYN_BRACKET   = $00FFECD9; // Sorotan bracket matching         (#D9ECFF)
  CLR_SYN_ERR_BG    = $00E8E8FD; // Latar baris error SQL            (#FDE8E8)
  CLR_SYN_ERR_FG    = $001C1CB7; // Teks/indikator baris error SQL   (#B71C1C)

  CLR_SYN_KEYWORD   = $00B33300; // Keyword SQL (biru tua)           (#0033B3)
  CLR_SYN_STRING    = $00177D06; // String literal (hijau)           (#067D17)
  CLR_SYN_COMMENT   = $008C8C8C; // Komentar SQL (abu-abu)           (#8C8C8C)
  CLR_SYN_NUMBER    = $00EB5017; // Literal angka (biru cerah)       (#1750EB)
  CLR_SYN_FUNCTION  = $009D3E7A; // Fungsi / tipe data SQL (ungu)    (#7A3E9D)
  CLR_SYN_SYMBOL    = $00555555; // Operator & tanda baca            (#555555)

{ TFrameQueryTab }

class function TFrameQueryTab.FieldTypeToLabel(AType: TDbFieldType): string; inline;
begin
  case AType of
    ftInteger:  Result := 'INT';
    ftBigInt:   Result := 'BIGINT';
    ftFloat:    Result := 'FLOAT';
    ftDecimal:  Result := 'DECIMAL';
    ftString:   Result := 'VARCHAR';
    ftText:     Result := 'TEXT';
    ftBoolean:  Result := 'BOOL';
    ftDate:     Result := 'DATE';
    ftTime:     Result := 'TIME';
    ftDateTime: Result := 'DATETIME';
    ftJson:     Result := 'JSON';
    ftBlob:     Result := 'BLOB';
    ftUuid:     Result := 'UUID';
  else
    Result := '';
  end;
end;

class function TFrameQueryTab.QuoteQualifiedTable(const ADialect: IDbDialect;
  const ASchema, ATable: string): string; inline;
begin
  if ASchema <> '' then
    Result := ADialect.QuoteIdent(ASchema) + '.' + ADialect.QuoteIdent(ATable)
  else
    Result := ADialect.QuoteIdent(ATable);
end;

constructor TFrameQueryTab.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FConn := nil;
  FVisualQuery := nil;
  FVisualMode := False;
  FExtraResultTabs := nil;
  FExtraGrids := nil;
  FActiveWorker := nil;
  FCurrentFilePath := '';
  FBrowseSchema := '';
  FBrowseTable := '';
  FLastBrowseWhere := '';
  FLastBrowseOrderBy := '';
  FPendingReloadAfterDml := False;
  FPendingDmlLabel := '';
  FIsBusy := False;
  FExecBaseLine := 1;
  FErrorStartLine := 0;
  FErrorEndLine := 0;

  InitSqlEditor;

  FDataGrid := TFrameDataGrid.Create(Self);
  FDataGrid.Parent := tsGrid;
  FDataGrid.Align := alClient;
  FDataGrid.OnQueryRequest := @OnGridQueryRequest;
  FDataGrid.OnRefreshRequest := @OnGridRefreshRequest;
  FDataGrid.OnExecuteDmlRequest := @OnGridExecuteDmlRequest;

  pcResult.ActivePage := tsGrid;
  ApplyEditorConfig;
  SetBusyState(False);
  UpdateExecStateLayout;
end;

destructor TFrameQueryTab.Destroy;
begin
  CancelRunningQuery;
  ClearExtraResultTabs;
  FConn := nil;
  inherited Destroy;
end;

procedure TFrameQueryTab.InitSqlEditor;
begin
  // 1. Highlighter SQL (Light Theme)
  FSynSql := TSynSQLSyn.Create(Self);
  FSynSql.SQLDialect := sqlStandard;

  FSynSql.KeyAttri.Foreground        := TColor(CLR_SYN_KEYWORD);
  FSynSql.KeyAttri.Style             := [fsBold];
  FSynSql.StringAttri.Foreground     := TColor(CLR_SYN_STRING);
  FSynSql.CommentAttri.Foreground    := TColor(CLR_SYN_COMMENT);
  FSynSql.CommentAttri.Style         := [fsItalic];
  FSynSql.NumberAttri.Foreground     := TColor(CLR_SYN_NUMBER);
  FSynSql.DataTypeAttri.Foreground   := TColor(CLR_SYN_FUNCTION);
  FSynSql.FunctionAttri.Foreground   := TColor(CLR_SYN_FUNCTION);
  FSynSql.SymbolAttri.Foreground     := TColor(CLR_SYN_SYMBOL);
  FSynSql.IdentifierAttri.Foreground := TColor(CLR_UI_TEXT);
  FSynSql.TableNameAttri.Foreground  := TColor(CLR_UI_TEXT);

  // 2. Editor TSynEdit + Line Numbers + Bracket Matching
  FSynEdit := TSynEdit.Create(Self);
  FSynEdit.Parent      := pnlEditor;
  FSynEdit.Align       := alClient;
  FSynEdit.BorderStyle := bsNone;
  FSynEdit.Color       := TColor(CLR_UI_SURFACE);
  FSynEdit.Font.Color  := TColor(CLR_UI_TEXT);
  FSynEdit.Font.Name   := 'Consolas';
  FSynEdit.Font.Size   := 10;
  FSynEdit.TabWidth    := 2;
  FSynEdit.WantTabs    := True;
  FSynEdit.RightEdge   := 0;
  FSynEdit.Highlighter := FSynSql;
  FSynEdit.Options     := FSynEdit.Options
    + [eoAutoIndent, eoBracketHighlight, eoSmartTabs, eoTabsToSpaces, eoTrimTrailingSpaces]
    - [eoScrollPastEol];

  FSynEdit.Gutter.Visible := True;
  FSynEdit.Gutter.Color   := TColor(CLR_SYN_GUTTER_BG);
  FSynEdit.Gutter.LineNumberPart.Visible := True;
  FSynEdit.Gutter.LineNumberPart.MarkupInfo.Foreground := TColor(CLR_SYN_GUTTER_FG);
  FSynEdit.Gutter.LineNumberPart.MarkupInfo.Background := TColor(CLR_SYN_GUTTER_BG);
  FSynEdit.Gutter.CodeFoldPart.Visible := False;
  FSynEdit.Gutter.ChangesPart.Visible  := False;
  FSynEdit.Gutter.MarksPart.Visible    := False;

  FSynEdit.LineHighlightColor.Background := TColor(CLR_SYN_LINE_BG);
  FSynEdit.LineHighlightColor.Foreground := clNone;
  FSynEdit.BracketMatchColor.Background  := TColor(CLR_SYN_BRACKET);
  FSynEdit.BracketMatchColor.Foreground  := clNone;
  FSynEdit.BracketMatchColor.Style       := [fsBold];
  FSynEdit.SelectedColor.Background      := TColor(CLR_UI_SEL_BG);
  FSynEdit.SelectedColor.Foreground      := TColor(CLR_UI_TEXT);

  FSynEdit.OnKeyDown           := @SynSqlKeyDown;
  FSynEdit.OnChange            := @SynSqlChange;
  FSynEdit.OnSpecialLineColors := @SynSqlSpecialLineColors;

  // 3. Schema-Aware Autocomplete (Ctrl+Space)
  FCompletion := TSynCompletion.Create(Self);
  FCompletion.Editor           := FSynEdit;
  FCompletion.ShortCut         := ShortCut(VK_SPACE, [ssCtrl]);
  FCompletion.CaseSensitive    := False;
  FCompletion.LinesInWindow    := 10;
  FCompletion.Width            := 380;
  FCompletion.OnExecute        := @OnCompletionExecute;
  FCompletion.OnCodeCompletion := @OnCodeCompletion;
end;

procedure TFrameQueryTab.EnsureVisualQueryCreated;
begin
  if FVisualQuery <> nil then
    Exit;

  FVisualQuery := TFrameVisualQuery.Create(Self);
  FVisualQuery.Name       := '';
  FVisualQuery.Parent     := Self;
  FVisualQuery.Align      := alClient;
  FVisualQuery.Visible    := False;
  FVisualQuery.OnApplySql := @OnVisualApplySql;

  if FConn <> nil then
    FVisualQuery.AttachConnection(FConn);
end;

procedure TFrameQueryTab.OnVisualApplySql(Sender: TObject; const ASql: string;
  AAutoRun: Boolean);
begin
  SetVisualMode(False);
  SetSqlText(ASql, AAutoRun);
  if (not AAutoRun) and FSynEdit.CanFocus then
    FSynEdit.SetFocus;
end;

procedure TFrameQueryTab.SetVisualMode(AEnabled: Boolean);
begin
  if FIsBusy and AEnabled then
    Exit;

  if AEnabled then
  begin
    EnsureVisualQueryCreated;
    FVisualMode := True;
    pnlEditor.Visible    := False;
    splEditor.Visible    := False;
    pcResult.Visible     := False;
    FVisualQuery.Visible := True;
    FVisualQuery.BringToFront;
    btnVisualDesign.Caption := 'SQL';
    btnVisualDesign.Hint    := 'Kembali ke Editor SQL & Hasil (Ctrl+D)';
    NotifyStatus('Mode Visual Query Designer');
  end
  else
  begin
    FVisualMode := False;
    if FVisualQuery <> nil then
      FVisualQuery.Visible := False;
    pcResult.Visible  := True;
    splEditor.Visible := True;
    pnlEditor.Visible := True;
    pnlEditor.Top     := pnlToolbar.Height;
    splEditor.Top     := pnlEditor.Top + pnlEditor.Height;
    btnVisualDesign.Caption := 'Visual';
    btnVisualDesign.Hint    := 'Buka Visual Query Designer (Ctrl+D)';
    if (FConn <> nil) and FConn.IsConnected then
      NotifyStatus('Siap')
    else
      NotifyStatus('Terputus');
    if FSynEdit.CanFocus then
      FSynEdit.SetFocus;
  end;
end;

procedure TFrameQueryTab.OpenVisualDesignWithTable(const ASchema, ATable: string);
begin
  SetVisualMode(True);
  if (FVisualQuery <> nil) and (Trim(ATable) <> '') then
    FVisualQuery.AddTableToCanvas(ASchema, ATable);
end;

procedure TFrameQueryTab.UpdateSqlHighlighterDialect;
begin
  if FSynSql = nil then
    Exit;

  if FConn = nil then
  begin
    FSynSql.SQLDialect := sqlStandard;
    Exit;
  end;

  case FConn.GetEngineType of
    deMySQL, deMariaDB: FSynSql.SQLDialect := sqlMySQL;
    dePostgreSQL:       FSynSql.SQLDialect := sqlPostgres;
  else
    FSynSql.SQLDialect := sqlStandard;
  end;
end;

procedure TFrameQueryTab.ClearErrorHighlight;
begin
  if (FErrorStartLine <> 0) or (FErrorEndLine <> 0) then
  begin
    FErrorStartLine := 0;
    FErrorEndLine   := 0;
    if FSynEdit <> nil then
      FSynEdit.Invalidate;
  end;
end;

procedure TFrameQueryTab.HighlightErrorLines(AStartLine, AEndLine: Integer);
var
  MaxLine: Integer;
begin
  if (FSynEdit = nil) or (AStartLine <= 0) then
    Exit;

  MaxLine := FSynEdit.Lines.Count;
  if MaxLine <= 0 then
    Exit;

  if AStartLine > MaxLine then
    AStartLine := MaxLine;
  if AEndLine < AStartLine then
    AEndLine := AStartLine
  else if AEndLine > MaxLine then
    AEndLine := MaxLine;

  FErrorStartLine := AStartLine;
  FErrorEndLine   := AEndLine;

  FSynEdit.CaretXY := Point(1, FErrorStartLine);
  FSynEdit.EnsureCursorPosVisible;
  FSynEdit.Invalidate;
end;

procedure TFrameQueryTab.SynSqlChange(Sender: TObject);
begin
  ClearErrorHighlight;
end;

procedure TFrameQueryTab.SynSqlSpecialLineColors(Sender: TObject; Line: Integer;
  var Special: Boolean; var FG, BG: TColor);
begin
  if (FErrorStartLine > 0) and (Line >= FErrorStartLine) and (Line <= FErrorEndLine) then
  begin
    Special := True;
    BG := TColor(CLR_SYN_ERR_BG);
    FG := TColor(CLR_SYN_ERR_FG);
  end;
end;

procedure TFrameQueryTab.ExtractCompletionContext(out AQualifier, APrefix: string);
var
  LineText: string;
  CaretX, P, PrefixStart, QualEnd, QualStart: Integer;

  function IsIdentChar(ACh: AnsiChar): Boolean; inline;
  begin
    Result := ACh in ['A'..'Z', 'a'..'z', '0'..'9', '_', '$'];
  end;

begin
  AQualifier := '';
  APrefix    := '';
  if FSynEdit = nil then
    Exit;

  LineText := FSynEdit.LineText;
  CaretX   := FSynEdit.CaretX;
  if CaretX > Length(LineText) + 1 then
    CaretX := Length(LineText) + 1;

  // Mundur untuk mengambil prefix kata saat ini
  P := CaretX - 1;
  while (P >= 1) and IsIdentChar(LineText[P]) do
    Dec(P);
  PrefixStart := P + 1;
  if PrefixStart <= CaretX - 1 then
    APrefix := Copy(LineText, PrefixStart, CaretX - PrefixStart);

  // Cek apakah didahului tanda titik (mis. "users." atau "public.")
  if (P >= 1) and (LineText[P] = '.') then
  begin
    Dec(P);
    if (P >= 1) and (LineText[P] in ['"', '`', ']']) then
      Dec(P);
    QualEnd := P;
    while (P >= 1) and IsIdentChar(LineText[P]) do
      Dec(P);
    QualStart := P + 1;
    if QualStart <= QualEnd then
      AQualifier := Copy(LineText, QualStart, QualEnd - QualStart + 1);
  end;
end;

function TFrameQueryTab.ResolveTableAlias(const AAlias: string): string;
var
  Sql: string;
  I, Len, StartPos: SizeInt;
  Tok, UpperTok, NextTok, ThirdTok: string;

  function NextToken(var APos: SizeInt): string;
  var
    QuoteCh: AnsiChar;
  begin
    Result := '';
    while APos <= Len do
    begin
      if Sql[APos] in [' ', #9, #10, #13] then
      begin
        Inc(APos);
        Continue;
      end;
      if (Sql[APos] = '-') and (APos < Len) and (Sql[APos + 1] = '-') then
      begin
        Inc(APos, 2);
        while (APos <= Len) and not (Sql[APos] in [#10, #13]) do
          Inc(APos);
        Continue;
      end;
      if Sql[APos] in ['"', '`'] then
      begin
        QuoteCh := Sql[APos];
        Inc(APos);
        StartPos := APos;
        while (APos <= Len) and (Sql[APos] <> QuoteCh) do
          Inc(APos);
        Result := Copy(Sql, StartPos, APos - StartPos);
        if APos <= Len then
          Inc(APos);
        Exit;
      end;
      if Sql[APos] in ['A'..'Z', 'a'..'z', '0'..'9', '_', '$'] then
      begin
        StartPos := APos;
        Inc(APos);
        while (APos <= Len) and (Sql[APos] in ['A'..'Z', 'a'..'z', '0'..'9', '_', '$']) do
          Inc(APos);
        Result := Copy(Sql, StartPos, APos - StartPos);
        Exit;
      end;
      Result := Sql[APos];
      Inc(APos);
      Exit;
    end;
  end;

begin
  Result := AAlias;
  if (Trim(AAlias) = '') or (FSynEdit = nil) then
    Exit;

  Sql := FSynEdit.Text;
  Len := Length(Sql);
  I := 1;

  while I <= Len do
  begin
    Tok := NextToken(I);
    if Tok = '' then
      Break;

    UpperTok := UpperCase(Tok);
    if (UpperTok = 'FROM') or (UpperTok = 'JOIN') or (UpperTok = 'UPDATE') then
    begin
      NextTok := NextToken(I);
      if (NextTok = '') or (NextTok = '(') then
        Continue;

      // Tangani format schema.table
      if (I <= Len) and (Sql[I] = '.') then
      begin
        Inc(I);
        NextTok := NextToken(I);
      end;

      if SameText(NextTok, AAlias) then
        Exit(NextTok);

      ThirdTok := NextToken(I);
      if SameText(ThirdTok, 'AS') then
        ThirdTok := NextToken(I);

      if (ThirdTok <> '') and SameText(ThirdTok, AAlias) then
        Exit(NextTok);
    end;
  end;
end;

procedure TFrameQueryTab.EnsureTableColumnsCached(const ATableName: string);
var
  Prof: TConnProfile;
  TargetSchema, Sql: string;
  Dialect: IDbDialect;
  RS: IDbResultSet;
  Affected: Int64;
  Elapsed: Double;
  Cols: TColumnMetaArray;
  C, ColCount: Integer;
begin
  if (FConn = nil) or (not FConn.IsConnected) or FIsBusy or (Trim(ATableName) = '') then
    Exit;

  Prof := FConn.GetProfile;
  TargetSchema := SchemaCache.FindTableSchema(Prof.Id, ATableName, Prof.Schema);
  if SchemaCache.HasTableColumns(Prof.Id, TargetSchema, ATableName) then
    Exit;

  // Muat kolom secara on-demand memakai query metadata ringan (0 baris)
  try
    Dialect := TDbDriverFactory.GetDialect(FConn.GetEngineType);
    Sql := 'SELECT * FROM ' + QuoteQualifiedTable(Dialect, TargetSchema, ATableName) + ' WHERE 1=0';
    Affected := 0;
    Elapsed  := 0.0;
    RS := FConn.ExecuteQuery(Sql, Affected, Elapsed);
    if (RS = nil) or (RS.GetFieldCount <= 0) then
      Exit;

    ColCount := RS.GetFieldCount;
    SetLength(Cols, ColCount);
    for C := 0 to ColCount - 1 do
    begin
      Cols[C] := Default(TColumnMeta);
      Cols[C].Name        := RS.GetFieldName(C);
      Cols[C].FieldType   := RS.GetFieldType(C);
      Cols[C].RawTypeName := FieldTypeToLabel(Cols[C].FieldType);
    end;

    SchemaCache.SetTableColumns(Prof.Id, TargetSchema, ATableName, Cols);
  except
    // Abaikan jika qualifier adalah nama skema atau tabel yang tidak ada
  end;
end;

procedure TFrameQueryTab.LoadBrowseTableContext;
var
  Dialect: IDbDialect;
  TableDef: TTableDef;
  ConnId: string;
begin
  if (FConn = nil) or (not FConn.IsConnected) or (FBrowseTable = '') then
  begin
    FDataGrid.ClearTableContext;
    Exit;
  end;

  ConnId := FConn.GetProfile.Id;
  try
    Dialect  := TDbDriverFactory.GetDialect(FConn.GetEngineType);
    TableDef := Dialect.DescribeTable(FConn, FBrowseSchema, FBrowseTable);
    FDataGrid.SetTableContext(ConnId, TableDef);
    if Length(TableDef.Columns) > 0 then
      SchemaCache.SetTableColumns(ConnId, TableDef.Meta.Schema, TableDef.Meta.Name, TableDef.Columns);
  except
    FDataGrid.ClearTableContext;
  end;
end;

procedure TFrameQueryTab.ReloadBrowseQuery;
var
  Dialect: IDbDialect;
  Sql: string;
begin
  if (FConn = nil) or (not FConn.IsConnected) or (FBrowseTable = '') then
    Exit;

  Dialect := TDbDriverFactory.GetDialect(FConn.GetEngineType);
  Sql := 'SELECT * FROM ' + QuoteQualifiedTable(Dialect, FBrowseSchema, FBrowseTable);
  if Trim(FLastBrowseWhere) <> '' then
    Sql := Sql + LineEnding + 'WHERE ' + Trim(FLastBrowseWhere);
  if Trim(FLastBrowseOrderBy) <> '' then
    Sql := Sql + LineEnding + 'ORDER BY ' + Trim(FLastBrowseOrderBy);
  Sql := Sql + ';';

  FSynEdit.Text := Sql;
  ExecuteSqlInternal(Sql, qwmQuery, False, 1);
end;

procedure TFrameQueryTab.OnCompletionExecute(Sender: TObject);
var
  ConnId, DefaultSchema, Qualifier, ResolvedQual, Prefix, LabelLine: string;
  Items: TAutoCompleteItemArray;
  I: Integer;
begin
  if FCompletion = nil then
    Exit;

  ExtractCompletionContext(Qualifier, Prefix);

  if FConn <> nil then
  begin
    ConnId        := FConn.GetProfile.Id;
    DefaultSchema := FConn.GetProfile.Schema;
  end
  else
  begin
    ConnId        := '';
    DefaultSchema := '';
  end;

  ResolvedQual := Qualifier;
  if Qualifier <> '' then
  begin
    ResolvedQual := ResolveTableAlias(Qualifier);
    EnsureTableColumnsCached(ResolvedQual);
  end;

  Items := SchemaCache.QuerySuggestions(
    ConnId,
    DefaultSchema,
    ResolvedQual,
    Prefix,
    (Qualifier = ''),
    MAX_AUTOCOMPLETE_ITEMS
  );

  FCompletion.ItemList.BeginUpdate;
  try
    FCompletion.ItemList.Clear;
    for I := 0 to High(Items) do
    begin
      if Items[I].Detail <> '' then
        LabelLine := Format('%s  [%s] %s', [
          Items[I].Name, TSchemaCache.KindToTag(Items[I].Kind), Items[I].Detail
        ])
      else
        LabelLine := Format('%s  [%s]', [
          Items[I].Name, TSchemaCache.KindToTag(Items[I].Kind)
        ]);
      FCompletion.ItemList.Add(LabelLine);
    end;
  finally
    FCompletion.ItemList.EndUpdate;
  end;

  FCompletion.CurrentString := Prefix;
end;

procedure TFrameQueryTab.OnCodeCompletion(var Value: string;
  SourceValue: string; var SourceStart, SourceEnd: TPoint;
  KeyChar: TUTF8Char; Shift: TShiftState);
var
  SpacePos: SizeInt;
begin
  // Ambil hanya nama identifier murni sebelum spasi deskripsi "  [TAG] detail"
  SpacePos := Pos(' ', Value);
  if SpacePos > 1 then
    Value := Copy(Value, 1, SpacePos - 1);
end;

procedure TFrameQueryTab.ApplyEditorConfig;
var
  I: Integer;
begin
  if FSynEdit <> nil then
  begin
    if Trim(AppConfig.UI.EditorFontName) <> '' then
      FSynEdit.Font.Name := AppConfig.UI.EditorFontName
    else
      FSynEdit.Font.Name := 'Consolas';

    if AppConfig.UI.EditorFontSize >= 8 then
      FSynEdit.Font.Size := AppConfig.UI.EditorFontSize
    else
      FSynEdit.Font.Size := 10;
  end;

  if FDataGrid <> nil then
    FDataGrid.ApplyLightTheme;

  for I := 0 to High(FExtraGrids) do
    if FExtraGrids[I] <> nil then
      FExtraGrids[I].ApplyLightTheme;
end;

procedure TFrameQueryTab.AttachConnection(const AConn: IDbConnection);
begin
  CancelRunningQuery;
  FConn := AConn;
  FBrowseSchema := '';
  FBrowseTable := '';
  FLastBrowseWhere := '';
  FLastBrowseOrderBy := '';
  FPendingReloadAfterDml := False;
  FPendingDmlLabel := '';
  FDataGrid.ClearTableContext;
  if FVisualQuery <> nil then
    FVisualQuery.AttachConnection(AConn);
  ClearErrorHighlight;
  UpdateSqlHighlighterDialect;
  SetBusyState(False);
  UpdateTxButtons;
end;

procedure TFrameQueryTab.SetSqlText(const ASql: string; AAutoRun: Boolean);
begin
  if FVisualMode then
    SetVisualMode(False);
  FBrowseSchema := '';
  FBrowseTable := '';
  FLastBrowseWhere := '';
  FLastBrowseOrderBy := '';
  FPendingReloadAfterDml := False;
  FPendingDmlLabel := '';
  FDataGrid.ClearTableContext;
  ClearErrorHighlight;
  FSynEdit.Text := ASql;
  if AAutoRun and (Trim(ASql) <> '') then
    RunCurrentSql;
end;

procedure TFrameQueryTab.BrowseTable(const ASchema, ATable: string);
begin
  if (FConn = nil) or (not FConn.IsConnected) or (Trim(ATable) = '') then
    Exit;

  if FVisualMode then
    SetVisualMode(False);

  FBrowseSchema      := Trim(ASchema);
  FBrowseTable       := Trim(ATable);
  FLastBrowseWhere   := '';
  FLastBrowseOrderBy := '';
  FDataGrid.SetFilterText('');
  ClearErrorHighlight;

  LoadBrowseTableContext;
  ReloadBrowseQuery;
end;

procedure TFrameQueryTab.RefreshTableContext(AReloadData: Boolean);
begin
  if (FConn = nil) or (not FConn.IsConnected) or (FBrowseTable = '') or FIsBusy then
    Exit;

  LoadBrowseTableContext;
  if AReloadData then
    ReloadBrowseQuery;
end;

function TFrameQueryTab.GetActiveSql(out ABaseLine: Integer): string;
begin
  if FSynEdit.SelAvail then
  begin
    if FSynEdit.BlockBegin.Y <= FSynEdit.BlockEnd.Y then
      ABaseLine := FSynEdit.BlockBegin.Y
    else
      ABaseLine := FSynEdit.BlockEnd.Y;
    Result := FSynEdit.SelText;
  end
  else
  begin
    ABaseLine := 1;
    Result := FSynEdit.Text;
  end;
end;

procedure TFrameQueryTab.SetBusyState(ABusy: Boolean);
var
  Connected: Boolean;
begin
  FIsBusy := ABusy;
  Connected := (FConn <> nil) and FConn.IsConnected;

  btnRun.Enabled          := Connected and (not ABusy);
  btnRunScript.Enabled    := Connected and (not ABusy);
  btnExplain.Enabled      := Connected and (not ABusy);
  btnCancel.Enabled       := ABusy;
  btnFormat.Enabled       := not ABusy;
  btnOpenSql.Enabled      := not ABusy;
  btnHistory.Enabled      := not ABusy;
  btnVisualDesign.Enabled := not ABusy;

  if ABusy then
  begin
    lblExecState.Font.Color := TColor(LightStyle.Palette.Accent);
    lblExecState.Caption := 'Menjalankan...';
  end
  else if Connected then
  begin
    lblExecState.Font.Color := TColor(LightStyle.Palette.TextSecondary);
    lblExecState.Caption := 'Siap';
  end
  else
  begin
    lblExecState.Font.Color := TColor(LightStyle.Palette.TextMuted);
    lblExecState.Caption := 'Terputus';
  end;

  UpdateTxButtons;
end;

procedure TFrameQueryTab.UpdateTxButtons;
var
  Connected, InTx: Boolean;
begin
  Connected := (FConn <> nil) and FConn.IsConnected;
  InTx := Connected and (not FIsBusy) and FConn.InTransaction;

  btnBeginTx.Enabled    := Connected and (not FIsBusy) and (not InTx);
  btnCommitTx.Enabled   := InTx;
  btnRollbackTx.Enabled := InTx;
end;

procedure TFrameQueryTab.UpdateExecStateLayout;
var
  StartX, AvailW: Integer;
begin
  StartX := btnVisualDesign.Left + btnVisualDesign.Width + 8;
  AvailW := pnlToolbar.ClientWidth - StartX - 8;
  if AvailW >= 76 then
  begin
    lblExecState.Left    := StartX;
    lblExecState.Width   := AvailW;
    lblExecState.Visible := True;
  end
  else
    lblExecState.Visible := False;
end;

procedure TFrameQueryTab.pnlToolbarResize(Sender: TObject);
begin
  UpdateExecStateLayout;
end;

procedure TFrameQueryTab.ClearExtraResultTabs;
var
  I: Integer;
begin
  for I := 0 to High(FExtraGrids) do
    if FExtraGrids[I] <> nil then
      FExtraGrids[I].CancelActiveExport;

  for I := High(FExtraResultTabs) downto 0 do
    FExtraResultTabs[I].Free;

  FExtraGrids := nil;
  FExtraResultTabs := nil;
  tsGrid.Caption := 'Hasil Data';
end;

procedure TFrameQueryTab.BindQueryResultSets(const AResult: TQueryWorkResult);
var
  ResCount, I: Integer;
  Tab: TTabSheet;
  Grid: TFrameDataGrid;
  Engine: TDbEngineType;
begin
  ClearExtraResultTabs;

  if FConn <> nil then
    Engine := FConn.GetEngineType
  else
    Engine := deSQLite;

  ResCount := Length(AResult.ResultSets);
  if ResCount = 0 then
  begin
    if (AResult.ResultSet <> nil) and (AResult.ResultSet.GetFieldCount > 0) then
    begin
      FDataGrid.BindResultSet(
        AResult.ResultSet,
        AResult.ElapsedMs,
        Engine,
        FBrowseSchema,
        FBrowseTable
      );
      tsGrid.Caption := 'Hasil Data';
    end;
    Exit;
  end;

  // Result Set #1 selalu ditempatkan pada tab utama tsGrid
  FDataGrid.BindResultSet(
    AResult.ResultSets[0].ResultSet,
    AResult.ResultSets[0].ElapsedMs,
    Engine,
    FBrowseSchema,
    FBrowseTable
  );

  if ResCount = 1 then
  begin
    tsGrid.Caption := 'Hasil Data';
    Exit;
  end;

  tsGrid.Caption := Format('Hasil #1 (%s)', [
    FormatFloat('#,##0', AResult.ResultSets[0].ResultSet.GetRowCount)
  ]);

  SetLength(FExtraResultTabs, ResCount - 1);
  SetLength(FExtraGrids, ResCount - 1);

  for I := 1 to ResCount - 1 do
  begin
    Tab := TTabSheet.Create(pcResult);
    Tab.PageControl := pcResult;
    Tab.PageIndex   := I;
    Tab.Caption     := Format('Hasil #%d (%s)', [
      I + 1,
      FormatFloat('#,##0', AResult.ResultSets[I].ResultSet.GetRowCount)
    ]);

    Grid := TFrameDataGrid.Create(Tab);
    Grid.Name   := '';
    Grid.Parent := Tab;
    Grid.Align  := alClient;
    Grid.BindResultSet(
      AResult.ResultSets[I].ResultSet,
      AResult.ResultSets[I].ElapsedMs,
      Engine,
      '',
      ''
    );

    FExtraResultTabs[I - 1] := Tab;
    FExtraGrids[I - 1]      := Grid;
  end;
end;

procedure TFrameQueryTab.AppendLog(const AText: string);
begin
  memMessages.Lines.Add(Format('[%s] %s', [FormatDateTime('hh:nn:ss', Now), AText]));
end;

procedure TFrameQueryTab.NotifyStatus(const AText: string);
begin
  lblExecState.Caption := AText;
  if Assigned(FOnStatusChange) then
    FOnStatusChange(Self, AText);
end;

procedure TFrameQueryTab.ExecuteSqlInternal(const ASql: string;
  AMode: TQueryWorkMode; ARecordHistory: Boolean; ABaseLine: Integer);
var
  SqlClean: string;
  Prof: TConnProfile;
  SafetyRes: TSafetyCheckResult;
begin
  if FIsBusy then
    Exit;

  if (FConn = nil) or (not FConn.IsConnected) then
  begin
    AppendLog('Koneksi database belum terhubung.');
    pcResult.ActivePage := tsMessages;
    Exit;
  end;

  SqlClean := Trim(ASql);
  if SqlClean = '' then
    Exit;

  // Pemeriksaan keamanan otomatis untuk koneksi PRODUCTION
  Prof := FConn.GetProfile;
  SafetyRes := TSafetyGuard.CheckExecutionSafety(SqlClean, Prof);
  if SafetyRes.RiskLevel <> srNone then
  begin
    if not TDlgProdConfirm.ExecuteConfirm(Self, Prof, SqlClean, SafetyRes) then
    begin
      AppendLog('Eksekusi dibatalkan oleh penjaga keamanan Production.');
      Exit;
    end;
  end;

  ClearErrorHighlight;
  if ABaseLine < 1 then
    FExecBaseLine := 1
  else
    FExecBaseLine := ABaseLine;

  SetBusyState(True);
  NotifyStatus('Menjalankan kueri...');

  case AMode of
    qwmScript:
      FActiveWorker := TQueryWorker.RunScript(
        FConn, ASql, @OnQueryCompleted, True, 0, ARecordHistory, True
      );
    qwmNonQuery:
      FActiveWorker := TQueryWorker.RunNonQuery(
        FConn, ASql, @OnQueryCompleted, 0, ARecordHistory, True
      );
  else
    FActiveWorker := TQueryWorker.RunQuery(
      FConn, ASql, @OnQueryCompleted, 0, ARecordHistory, True
    );
  end;
end;

procedure TFrameQueryTab.OnQueryCompleted(const AResult: TQueryWorkResult);
var
  I, ResCount, AbsErrStart, AbsErrEnd, StmtAbsLine: Integer;
  Item: TScriptStatementResult;
  StatusMsg, DmlLabel: string;
  HasResults, WasDmlReload: Boolean;
begin
  FActiveWorker := nil;
  WasDmlReload := FPendingReloadAfterDml;
  DmlLabel     := FPendingDmlLabel;
  FPendingReloadAfterDml := False;
  FPendingDmlLabel       := '';

  SetBusyState(False);

  for I := 0 to High(AResult.ServerMessages) do
    AppendLog('SERVER: ' + AResult.ServerMessages[I]);

  if AResult.Cancelled then
  begin
    AppendLog(Format('Kueri dibatalkan (%.2f ms).', [AResult.ElapsedMs]));
    NotifyStatus('Dibatalkan');
    pcResult.ActivePage := tsMessages;
    Exit;
  end;

  // Log detail per-statement jika ada eksekusi multi-statement / skrip
  if Length(AResult.ScriptReport.Items) > 0 then
  begin
    for I := 0 to High(AResult.ScriptReport.Items) do
    begin
      Item := AResult.ScriptReport.Items[I];
      StmtAbsLine := FExecBaseLine + Item.StartLine - 1;
      if Item.Success then
        AppendLog(Format('Stmt #%d (baris %d) OK (%d baris, %.2f ms): %s', [
          Item.StatementIndex, StmtAbsLine, Item.AffectedRows,
          Item.ElapsedMs, Item.SqlPreview
        ]))
      else
        AppendLog(Format('Stmt #%d (baris %d) GAGAL: %s | %s', [
          Item.StatementIndex, StmtAbsLine, Item.ErrorMessage, Item.SqlPreview
        ]));
    end;
  end;

  if not AResult.Success then
  begin
    ClearExtraResultTabs;
    AbsErrStart := 0;
    AbsErrEnd   := 0;
    if (not WasDmlReload) and (AResult.ErrorLine > 0) then
    begin
      AbsErrStart := FExecBaseLine + AResult.ErrorLine - 1;
      if AResult.ErrorEndLine >= AResult.ErrorLine then
        AbsErrEnd := FExecBaseLine + AResult.ErrorEndLine - 1
      else
        AbsErrEnd := AbsErrStart;
      HighlightErrorLines(AbsErrStart, AbsErrEnd);
    end;

    if AbsErrStart > 0 then
    begin
      if AResult.SqlState <> '' then
        AppendLog(Format('ERROR baris %d [%s]: %s (%.2f ms)', [
          AbsErrStart, AResult.SqlState, AResult.ErrorMessage, AResult.ElapsedMs
        ]))
      else
        AppendLog(Format('ERROR baris %d: %s (%.2f ms)', [
          AbsErrStart, AResult.ErrorMessage, AResult.ElapsedMs
        ]));
      NotifyStatus(Format('Error (baris %d)', [AbsErrStart]));
    end
    else
    begin
      if AResult.SqlState <> '' then
        AppendLog(Format('ERROR [%s]: %s (%.2f ms)', [
          AResult.SqlState, AResult.ErrorMessage, AResult.ElapsedMs
        ]))
      else
        AppendLog(Format('ERROR: %s (%.2f ms)', [
          AResult.ErrorMessage, AResult.ElapsedMs
        ]));
      NotifyStatus('Error');
    end;

    lblExecState.Font.Color := TColor(LightStyle.Palette.EnvProdFg);
    pcResult.ActivePage := tsMessages;
    Exit;
  end;

  // Muat ulang otomatis tabel setelah Row CRUD (INSERT/UPDATE/DELETE) berhasil
  if WasDmlReload then
  begin
    if DmlLabel = '' then
      DmlLabel := 'Mutasi data';
    AppendLog(Format('%s berhasil (%.2f ms). Memuat ulang data tabel...', [
      DmlLabel, AResult.ElapsedMs
    ]));
    NotifyStatus(DmlLabel + ' OK');
    if FBrowseTable <> '' then
      ReloadBrowseQuery;
    Exit;
  end;

  ResCount := Length(AResult.ResultSets);
  HasResults := (ResCount > 0) or ((AResult.ResultSet <> nil) and (AResult.ResultSet.GetFieldCount > 0));

  if HasResults then
    BindQueryResultSets(AResult)
  else
    ClearExtraResultTabs;

  if ResCount > 1 then
  begin
    StatusMsg := Format('%d hasil | %.2f ms', [ResCount, AResult.ElapsedMs]);
    AppendLog('Multi-query selesai: ' + StatusMsg);
    NotifyStatus(StatusMsg);
    pcResult.ActivePage := tsGrid;
  end
  else if HasResults then
  begin
    if ResCount = 1 then
      StatusMsg := Format('%s baris | %.2f ms', [
        FormatFloat('#,##0', AResult.ResultSets[0].ResultSet.GetRowCount),
        AResult.ElapsedMs
      ])
    else
      StatusMsg := Format('%s baris | %.2f ms', [
        FormatFloat('#,##0', AResult.ResultSet.GetRowCount),
        AResult.ElapsedMs
      ]);
    AppendLog('Query selesai: ' + StatusMsg);
    NotifyStatus(StatusMsg);
    pcResult.ActivePage := tsGrid;
  end
  else if AResult.Mode = qwmScript then
  begin
    StatusMsg := Format('Skrip: %d/%d OK (%.2f ms)', [
      AResult.ScriptReport.SucceededCount,
      AResult.ScriptReport.TotalStatements,
      AResult.ElapsedMs
    ]);
    AppendLog(StatusMsg);
    NotifyStatus(StatusMsg);
    pcResult.ActivePage := tsMessages;
  end
  else
  begin
    StatusMsg := Format('%s baris terpengaruh | %.2f ms', [
      FormatFloat('#,##0', AResult.AffectedRows),
      AResult.ElapsedMs
    ]);
    AppendLog('Perintah berhasil: ' + StatusMsg);
    NotifyStatus(StatusMsg);
    pcResult.ActivePage := tsMessages;
  end;
end;

procedure TFrameQueryTab.OnGridQueryRequest(Sender: TObject;
  const AWhereClause, AOrderByClause: string);
begin
  if (FConn = nil) or (not FConn.IsConnected) or (FBrowseTable = '') then
    Exit;

  FLastBrowseWhere   := Trim(AWhereClause);
  FLastBrowseOrderBy := Trim(AOrderByClause);
  ReloadBrowseQuery;
end;

procedure TFrameQueryTab.OnGridRefreshRequest(Sender: TObject);
begin
  if FBrowseTable <> '' then
    ReloadBrowseQuery
  else
    RunCurrentSql;
end;

procedure TFrameQueryTab.OnGridExecuteDmlRequest(Sender: TObject;
  const ASql, AActionLabel: string);
var
  SqlClean: string;
begin
  SqlClean := Trim(ASql);
  if FIsBusy or (FConn = nil) or (not FConn.IsConnected) or (SqlClean = '') then
    Exit;

  FPendingReloadAfterDml := True;
  FPendingDmlLabel       := Trim(AActionLabel);
  ExecuteSqlInternal(SqlClean, qwmScript, True, 1);

  // Jika dibatalkan oleh penjaga keamanan Production sebelum worker dimulai
  if not FIsBusy then
  begin
    FPendingReloadAfterDml := False;
    FPendingDmlLabel       := '';
  end;
end;

procedure TFrameQueryTab.RunCurrentSql;
var
  Sql: string;
  BaseLine: Integer;
begin
  if FVisualMode then
  begin
    if FVisualQuery <> nil then
    begin
      Sql := FVisualQuery.GetGeneratedSql;
      if Sql <> '' then
        OnVisualApplySql(Self, Sql, True);
    end;
    Exit;
  end;

  Sql := GetActiveSql(BaseLine);
  ExecuteSqlInternal(Sql, qwmQuery, True, BaseLine);
end;

procedure TFrameQueryTab.RunCurrentScript;
var
  Sql: string;
  BaseLine: Integer;
begin
  if FVisualMode then
    SetVisualMode(False);

  Sql := GetActiveSql(BaseLine);
  ExecuteSqlInternal(Sql, qwmScript, True, BaseLine);
end;

procedure TFrameQueryTab.CancelRunningQuery;
begin
  if FActiveWorker <> nil then
  begin
    FActiveWorker.CancelExecution;
    lblExecState.Caption := 'Membatalkan...';
    btnCancel.Enabled := False;
  end;
end;

procedure TFrameQueryTab.OpenQueryHistory;
var
  ConnId, SelectedSql: string;
begin
  if FIsBusy then
    Exit;

  if FConn <> nil then
    ConnId := FConn.GetProfile.Id
  else
    ConnId := '';

  if TDlgQueryHistory.ExecuteSelectSql(Self, ConnId, SelectedSql) then
  begin
    SetSqlText(SelectedSql, False);
    if FSynEdit.CanFocus then
      FSynEdit.SetFocus;
  end;
end;

procedure TFrameQueryTab.btnRunClick(Sender: TObject);
begin
  RunCurrentSql;
end;

procedure TFrameQueryTab.btnRunScriptClick(Sender: TObject);
begin
  RunCurrentScript;
end;

procedure TFrameQueryTab.btnCancelClick(Sender: TObject);
begin
  CancelRunningQuery;
end;

procedure TFrameQueryTab.btnExplainClick(Sender: TObject);
var
  Sql: string;
  BaseLine: Integer;
  Dialect: IDbDialect;
begin
  if (FConn = nil) or (not FConn.IsConnected) or FIsBusy then
    Exit;

  if FVisualMode then
    SetVisualMode(False);

  Sql := Trim(GetActiveSql(BaseLine));
  if Sql = '' then
    Exit;

  Dialect := TDbDriverFactory.GetDialect(FConn.GetEngineType);
  ExecuteSqlInternal(Dialect.BuildExplainQuery(Sql), qwmQuery, False, BaseLine);
end;

class function TFrameQueryTab.FormatSqlText(const ASql: string;
  AUppercaseKeywords: Boolean): string;
const
  KEYWORDS: array[0..31] of string = (
    'SELECT', 'FROM', 'WHERE', 'AND', 'OR', 'NOT', 'IN', 'IS', 'NULL',
    'INNER', 'LEFT', 'RIGHT', 'OUTER', 'FULL', 'CROSS', 'JOIN', 'ON',
    'GROUP', 'BY', 'HAVING', 'ORDER', 'ASC', 'DESC', 'LIMIT', 'OFFSET',
    'INSERT', 'INTO', 'VALUES', 'UPDATE', 'SET', 'DELETE', 'AS'
  );
  NEWLINE_CLAUSES: array[0..7] of string = (
    'FROM', 'WHERE', 'INNER', 'LEFT', 'RIGHT', 'GROUP', 'ORDER', 'LIMIT'
  );

  function IsKeyword(const AWord: string): Boolean;
  var
    K: Integer;
  begin
    for K := Low(KEYWORDS) to High(KEYWORDS) do
      if AWord = KEYWORDS[K] then
        Exit(True);
    Result := False;
  end;

  function IsClauseStart(const AWord: string): Boolean;
  var
    K: Integer;
  begin
    for K := Low(NEWLINE_CLAUSES) to High(NEWLINE_CLAUSES) do
      if AWord = NEWLINE_CLAUSES[K] then
        Exit(True);
    Result := False;
  end;

var
  I, Len, StartPos: SizeInt;
  Ch, QuoteCh: AnsiChar;
  WordStr, UpperWord: string;
  SB: TStringBuilder;
  PrevSpace: Boolean;
begin
  Len := Length(ASql);
  if Len = 0 then
    Exit('');

  SB := TStringBuilder.Create(Len + 64);
  try
    I := 1;
    PrevSpace := True;

    while I <= Len do
    begin
      Ch := ASql[I];

      // Pertahankan string literal & quoted identifier apa adanya
      if Ch in ['''', '"', '`'] then
      begin
        QuoteCh := Ch;
        StartPos := I;
        Inc(I);
        while I <= Len do
        begin
          if ASql[I] = QuoteCh then
          begin
            Inc(I);
            if (I <= Len) and (ASql[I] = QuoteCh) then
              Inc(I)
            else
              Break;
          end
          else
            Inc(I);
        end;
        SB.Append(Copy(ASql, StartPos, I - StartPos));
        PrevSpace := False;
        Continue;
      end;

      // Pertahankan komentar baris -- ...
      if (Ch = '-') and (I < Len) and (ASql[I + 1] = '-') then
      begin
        StartPos := I;
        while (I <= Len) and not (ASql[I] in [#10, #13]) do
          Inc(I);
        SB.Append(Copy(ASql, StartPos, I - StartPos)).Append(LineEnding);
        PrevSpace := True;
        Continue;
      end;

      // Normalisasi whitespace beruntun
      if Ch in [' ', #9, #10, #13] then
      begin
        if not PrevSpace then
        begin
          SB.Append(' ');
          PrevSpace := True;
        end;
        Inc(I);
        Continue;
      end;

      // Identifikasi kata / keyword SQL
      if Ch in ['A'..'Z', 'a'..'z', '_'] then
      begin
        StartPos := I;
        Inc(I);
        while (I <= Len) and (ASql[I] in ['A'..'Z', 'a'..'z', '0'..'9', '_']) do
          Inc(I);

        WordStr := Copy(ASql, StartPos, I - StartPos);
        UpperWord := UpperCase(WordStr);

        if IsClauseStart(UpperWord) and (SB.Length > 0) then
          SB.Append(LineEnding);

        if AUppercaseKeywords and IsKeyword(UpperWord) then
          SB.Append(UpperWord)
        else
          SB.Append(WordStr);

        PrevSpace := False;
        Continue;
      end;

      SB.Append(Ch);
      PrevSpace := False;
      Inc(I);
    end;

    Result := Trim(SB.ToString);
  finally
    SB.Free;
  end;
end;

procedure TFrameQueryTab.btnFormatClick(Sender: TObject);
begin
  if FVisualMode then
    SetVisualMode(False);
  if Trim(FSynEdit.Text) = '' then
    Exit;
  ClearErrorHighlight;
  FSynEdit.Text := FormatSqlText(FSynEdit.Text, AppConfig.Query.FormatUppercaseKeywords);
end;

procedure TFrameQueryTab.btnHistoryClick(Sender: TObject);
begin
  OpenQueryHistory;
end;

procedure TFrameQueryTab.btnVisualDesignClick(Sender: TObject);
begin
  SetVisualMode(not FVisualMode);
end;

procedure TFrameQueryTab.btnBeginTxClick(Sender: TObject);
begin
  if (FConn = nil) or (not FConn.IsConnected) or FIsBusy then
    Exit;
  try
    FConn.BeginTransaction;
    AppendLog('Transaksi dimulai (BEGIN).');
    UpdateTxButtons;
  except
    on E: Exception do
      AppendLog('Gagal BEGIN: ' + E.Message);
  end;
end;

procedure TFrameQueryTab.btnCommitTxClick(Sender: TObject);
begin
  if (FConn = nil) or (not FConn.IsConnected) or FIsBusy then
    Exit;
  try
    FConn.CommitTransaction;
    AppendLog('Transaksi disimpan (COMMIT).');
    UpdateTxButtons;
  except
    on E: Exception do
      AppendLog('Gagal COMMIT: ' + E.Message);
  end;
end;

procedure TFrameQueryTab.btnRollbackTxClick(Sender: TObject);
begin
  if (FConn = nil) or (not FConn.IsConnected) or FIsBusy then
    Exit;
  try
    FConn.RollbackTransaction;
    AppendLog('Transaksi dibatalkan (ROLLBACK).');
    UpdateTxButtons;
  except
    on E: Exception do
      AppendLog('Gagal ROLLBACK: ' + E.Message);
  end;
end;

procedure TFrameQueryTab.btnOpenSqlClick(Sender: TObject);
begin
  if FCurrentFilePath <> '' then
    dlgOpenSql.FileName := FCurrentFilePath;

  if dlgOpenSql.Execute then
  begin
    if FVisualMode then
      SetVisualMode(False);
    ClearErrorHighlight;
    FSynEdit.Lines.LoadFromFile(dlgOpenSql.FileName);
    FCurrentFilePath := dlgOpenSql.FileName;
    AppendLog('File dimuat: ' + FCurrentFilePath);
  end;
end;

procedure TFrameQueryTab.btnSaveSqlClick(Sender: TObject);
begin
  if FCurrentFilePath <> '' then
    dlgSaveSql.FileName := FCurrentFilePath;

  if dlgSaveSql.Execute then
  begin
    FSynEdit.Lines.SaveToFile(dlgSaveSql.FileName);
    FCurrentFilePath := dlgSaveSql.FileName;
    AppendLog('File disimpan: ' + FCurrentFilePath);
  end;
end;

procedure TFrameQueryTab.SynSqlKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if (Key = VK_F9) and (Shift = []) then
  begin
    Key := 0;
    RunCurrentSql;
  end
  else if (Key = VK_RETURN) and (Shift = [ssCtrl]) then
  begin
    Key := 0;
    RunCurrentSql;
  end
  else if (Key = VK_F9) and (Shift = [ssCtrl, ssShift]) then
  begin
    Key := 0;
    RunCurrentScript;
  end
  else if (Key = VK_ESCAPE) and FIsBusy then
  begin
    Key := 0;
    CancelRunningQuery;
  end
  else if (Key = Ord('D')) and (Shift = [ssCtrl]) then
  begin
    Key := 0;
    SetVisualMode(not FVisualMode);
  end
  else if (Key = Ord('H')) and (Shift = [ssCtrl]) then
  begin
    Key := 0;
    OpenQueryHistory;
  end
  else if (Key = Ord('O')) and (Shift = [ssCtrl]) then
  begin
    Key := 0;
    btnOpenSqlClick(Sender);
  end
  else if (Key = Ord('S')) and (Shift = [ssCtrl]) then
  begin
    Key := 0;
    btnSaveSqlClick(Sender);
  end;
end;

end.
