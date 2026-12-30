unit uFrameQueryTab;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, Dialogs, ComCtrls, StdCtrls,
  ExtCtrls, LCLType,
  uAppConfig, uDbTypes, uDbInterfaces, uDrvFactory,
  uSafetyGuard, uDlgProdConfirm, uQueryWorker,
  uFrameDataGrid, uWin32LightStyle;

type
  TQueryTabStatusEvent = procedure(Sender: TObject; const AStatusText: string) of object;

  // =========================================================================
  // TAB EDITOR KUERI SQL & HASIL (NON-BLOCKING WORKER + VIRTUAL GRID + TX)
  // =========================================================================
  TFrameQueryTab = class(TFrame)
    btnBeginTx: TButton;
    btnCancel: TButton;
    btnCommitTx: TButton;
    btnExplain: TButton;
    btnFormat: TButton;
    btnOpenSql: TButton;
    btnRollbackTx: TButton;
    btnRun: TButton;
    btnRunScript: TButton;
    btnSaveSql: TButton;
    dlgOpenSql: TOpenDialog;
    dlgSaveSql: TSaveDialog;
    lblExecState: TLabel;
    memMessages: TMemo;
    memSql: TMemo;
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
    procedure btnOpenSqlClick(Sender: TObject);
    procedure btnRollbackTxClick(Sender: TObject);
    procedure btnRunClick(Sender: TObject);
    procedure btnRunScriptClick(Sender: TObject);
    procedure btnSaveSqlClick(Sender: TObject);
    procedure memSqlKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
  private
    FConn: IDbConnection;
    FDataGrid: TFrameDataGrid;
    FActiveWorker: TQueryWorker;
    FCurrentFilePath: string;
    FBrowseSchema: string;
    FBrowseTable: string;
    FIsBusy: Boolean;
    FOnStatusChange: TQueryTabStatusEvent;

    class function QuoteQualifiedTable(const ADialect: IDbDialect;
      const ASchema, ATable: string): string; inline;
    function GetActiveSql: string;
    procedure SetBusyState(ABusy: Boolean);
    procedure UpdateTxButtons;
    procedure AppendLog(const AText: string);
    procedure NotifyStatus(const AText: string);
    procedure ExecuteSqlInternal(const ASql: string; AMode: TQueryWorkMode;
      ARecordHistory: Boolean = True);
    procedure OnQueryCompleted(const AResult: TQueryWorkResult);
    procedure OnGridQueryRequest(Sender: TObject; const AWhereClause,
      AOrderByClause: string);
    procedure OnGridRefreshRequest(Sender: TObject);
    class function FormatSqlText(const ASql: string;
      AUppercaseKeywords: Boolean): string;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;

    procedure ApplyEditorConfig;
    procedure AttachConnection(const AConn: IDbConnection);
    procedure SetSqlText(const ASql: string; AAutoRun: Boolean = False);
    procedure BrowseTable(const ASchema, ATable: string);
    procedure RunCurrentSql;
    procedure RunCurrentScript;
    procedure CancelRunningQuery;

    property Connection: IDbConnection read FConn;
    property DataGrid: TFrameDataGrid read FDataGrid;
    property CurrentFilePath: string read FCurrentFilePath;
    property IsBusy: Boolean read FIsBusy;
    property OnStatusChange: TQueryTabStatusEvent read FOnStatusChange write FOnStatusChange;
  end;

implementation

{$R *.lfm}

{ TFrameQueryTab }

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
  FActiveWorker := nil;
  FCurrentFilePath := '';
  FBrowseSchema := '';
  FBrowseTable := '';
  FIsBusy := False;

  FDataGrid := TFrameDataGrid.Create(Self);
  FDataGrid.Parent := tsGrid;
  FDataGrid.Align := alClient;
  FDataGrid.OnQueryRequest := @OnGridQueryRequest;
  FDataGrid.OnRefreshRequest := @OnGridRefreshRequest;

  pcResult.ActivePage := tsGrid;
  ApplyEditorConfig;
  SetBusyState(False);
end;

destructor TFrameQueryTab.Destroy;
begin
  CancelRunningQuery;
  FConn := nil;
  inherited Destroy;
end;

procedure TFrameQueryTab.ApplyEditorConfig;
begin
  if Trim(AppConfig.UI.EditorFontName) <> '' then
    memSql.Font.Name := AppConfig.UI.EditorFontName
  else
    memSql.Font.Name := 'Consolas';

  if AppConfig.UI.EditorFontSize >= 8 then
    memSql.Font.Size := AppConfig.UI.EditorFontSize
  else
    memSql.Font.Size := 10;

  if FDataGrid <> nil then
    FDataGrid.ApplyLightTheme;
end;

procedure TFrameQueryTab.AttachConnection(const AConn: IDbConnection);
begin
  CancelRunningQuery;
  FConn := AConn;
  FBrowseSchema := '';
  FBrowseTable := '';
  SetBusyState(False);
  UpdateTxButtons;
end;

procedure TFrameQueryTab.SetSqlText(const ASql: string; AAutoRun: Boolean);
begin
  FBrowseSchema := '';
  FBrowseTable := '';
  memSql.Text := ASql;
  if AAutoRun and (Trim(ASql) <> '') then
    RunCurrentSql;
end;

procedure TFrameQueryTab.BrowseTable(const ASchema, ATable: string);
var
  Dialect: IDbDialect;
  Sql: string;
begin
  if (FConn = nil) or (not FConn.IsConnected) or (Trim(ATable) = '') then
    Exit;

  FBrowseSchema := Trim(ASchema);
  FBrowseTable  := Trim(ATable);
  FDataGrid.SetFilterText('');

  Dialect := TDbDriverFactory.GetDialect(FConn.GetEngineType);
  Sql := 'SELECT * FROM ' + QuoteQualifiedTable(Dialect, FBrowseSchema, FBrowseTable) + ';';
  memSql.Text := Sql;
  ExecuteSqlInternal(Sql, qwmQuery, False);
end;

function TFrameQueryTab.GetActiveSql: string;
begin
  if memSql.SelLength > 0 then
    Result := Trim(memSql.SelText)
  else
    Result := Trim(memSql.Text);
end;

procedure TFrameQueryTab.SetBusyState(ABusy: Boolean);
var
  Connected: Boolean;
begin
  FIsBusy := ABusy;
  Connected := (FConn <> nil) and FConn.IsConnected;

  btnRun.Enabled       := Connected and (not ABusy);
  btnRunScript.Enabled := Connected and (not ABusy);
  btnExplain.Enabled   := Connected and (not ABusy);
  btnCancel.Enabled    := ABusy;
  btnFormat.Enabled    := not ABusy;
  btnOpenSql.Enabled   := not ABusy;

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
  AMode: TQueryWorkMode; ARecordHistory: Boolean);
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

  SetBusyState(True);
  NotifyStatus('Menjalankan kueri...');

  case AMode of
    qwmScript:
      FActiveWorker := TQueryWorker.RunScript(
        FConn, SqlClean, @OnQueryCompleted, True, 0, ARecordHistory, True
      );
    qwmNonQuery:
      FActiveWorker := TQueryWorker.RunNonQuery(
        FConn, SqlClean, @OnQueryCompleted, 0, ARecordHistory, True
      );
  else
    FActiveWorker := TQueryWorker.RunQuery(
      FConn, SqlClean, @OnQueryCompleted, 0, ARecordHistory, True
    );
  end;
end;

procedure TFrameQueryTab.OnQueryCompleted(const AResult: TQueryWorkResult);
var
  I: Integer;
  Item: TScriptStatementResult;
  StatusMsg: string;
begin
  FActiveWorker := nil;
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

  if AResult.Mode = qwmScript then
  begin
    for I := 0 to High(AResult.ScriptReport.Items) do
    begin
      Item := AResult.ScriptReport.Items[I];
      if Item.Success then
        AppendLog(Format('Stmt #%d OK (%d baris, %.2f ms): %s', [
          Item.StatementIndex, Item.AffectedRows, Item.ElapsedMs, Item.SqlPreview
        ]))
      else
        AppendLog(Format('Stmt #%d GAGAL: %s | %s', [
          Item.StatementIndex, Item.ErrorMessage, Item.SqlPreview
        ]));
    end;

    StatusMsg := Format('Skrip: %d/%d sukses (%.2f ms)', [
      AResult.ScriptReport.SucceededCount,
      AResult.ScriptReport.TotalStatements,
      AResult.ElapsedMs
    ]);
    AppendLog(StatusMsg);
    NotifyStatus(StatusMsg);
    pcResult.ActivePage := tsMessages;
    Exit;
  end;

  if not AResult.Success then
  begin
    if AResult.SqlState <> '' then
      AppendLog(Format('ERROR [%s]: %s (%.2f ms)', [
        AResult.SqlState, AResult.ErrorMessage, AResult.ElapsedMs
      ]))
    else
      AppendLog(Format('ERROR: %s (%.2f ms)', [
        AResult.ErrorMessage, AResult.ElapsedMs
      ]));

    lblExecState.Font.Color := TColor(LightStyle.Palette.EnvProdFg);
    NotifyStatus('Error');
    pcResult.ActivePage := tsMessages;
    Exit;
  end;

  if AResult.ResultSet <> nil then
  begin
    FDataGrid.BindResultSet(
      AResult.ResultSet,
      AResult.ElapsedMs,
      FConn.GetEngineType,
      FBrowseSchema,
      FBrowseTable
    );
    StatusMsg := Format('%s baris | %.2f ms', [
      FormatFloat('#,##0', AResult.ResultSet.GetRowCount),
      AResult.ElapsedMs
    ]);
    AppendLog('Query selesai: ' + StatusMsg);
    NotifyStatus(StatusMsg);
    pcResult.ActivePage := tsGrid;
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
var
  Dialect: IDbDialect;
  Sql: string;
begin
  if (FConn = nil) or (not FConn.IsConnected) or (FBrowseTable = '') then
    Exit;

  Dialect := TDbDriverFactory.GetDialect(FConn.GetEngineType);
  Sql := 'SELECT * FROM ' + QuoteQualifiedTable(Dialect, FBrowseSchema, FBrowseTable);
  if Trim(AWhereClause) <> '' then
    Sql := Sql + LineEnding + 'WHERE ' + Trim(AWhereClause);
  if Trim(AOrderByClause) <> '' then
    Sql := Sql + LineEnding + 'ORDER BY ' + Trim(AOrderByClause);
  Sql := Sql + ';';

  memSql.Text := Sql;
  ExecuteSqlInternal(Sql, qwmQuery, False);
end;

procedure TFrameQueryTab.OnGridRefreshRequest(Sender: TObject);
begin
  RunCurrentSql;
end;

procedure TFrameQueryTab.RunCurrentSql;
begin
  ExecuteSqlInternal(GetActiveSql, qwmQuery, True);
end;

procedure TFrameQueryTab.RunCurrentScript;
begin
  ExecuteSqlInternal(GetActiveSql, qwmScript, True);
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
  Dialect: IDbDialect;
begin
  if (FConn = nil) or (not FConn.IsConnected) or FIsBusy then
    Exit;

  Sql := GetActiveSql;
  if Sql = '' then
    Exit;

  Dialect := TDbDriverFactory.GetDialect(FConn.GetEngineType);
  ExecuteSqlInternal(Dialect.BuildExplainQuery(Sql), qwmQuery, False);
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
  if Trim(memSql.Text) = '' then
    Exit;
  memSql.Text := FormatSqlText(memSql.Text, AppConfig.Query.FormatUppercaseKeywords);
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
    memSql.Lines.LoadFromFile(dlgOpenSql.FileName);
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
    memSql.Lines.SaveToFile(dlgSaveSql.FileName);
    FCurrentFilePath := dlgSaveSql.FileName;
    AppendLog('File disimpan: ' + FCurrentFilePath);
  end;
end;

procedure TFrameQueryTab.memSqlKeyDown(Sender: TObject; var Key: Word;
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
