unit uQueryWorker;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Windows,
  uAppConstants, uDbTypes, uDbInterfaces, uWorkspaceStore, uAudioManager;

type
  TQueryWorkMode = (
    qwmQuery,
    qwmNonQuery,
    qwmScript
  );

  // Satu hasil SELECT/result set untuk ditampilkan pada Multi-Result Tab
  TQueryResultSetItem = record
    StatementIndex: Integer;
    Title: string;
    SqlPreview: string;
    ResultSet: IDbResultSet;
    AffectedRows: Int64;
    ElapsedMs: Double;
  end;
  TQueryResultSetArray = array of TQueryResultSetItem;

  // =========================================================================
  // STRUKTUR HASIL EKSEKUSI ASINKRON UNTUK DIKIRIM KE MAIN THREAD (GUI)
  // =========================================================================
  TQueryWorkResult = record
    WorkId: Int64;
    Mode: TQueryWorkMode;
    Success: Boolean;
    Cancelled: Boolean;
    SqlText: string;
    ResultSet: IDbResultSet;
    ResultSets: TQueryResultSetArray;
    ScriptReport: TScriptExecutionReport;
    AffectedRows: Int64;
    ElapsedMs: Double;
    ErrorCode: Integer;
    SqlState: string;
    ErrorMessage: string;
    ErrorLine: Integer;     // Baris error (1-based) relatif terhadap SqlText, 0 jika tidak ada
    ErrorEndLine: Integer;  // Baris akhir statement yang gagal (1-based), 0 jika tidak ada
    ServerMessages: TStringArray;
  end;

  TQueryCompletedEvent = procedure(const AResult: TQueryWorkResult) of object;

  // =========================================================================
  // WORKER THREAD EKSEKUSI SQL NON-BLOCKING (PURE FPC, ZERO LCL, WIN64)
  // Menjalankan query di background agar UI tetap responsif & dapat dibatalkan
  // =========================================================================
  TQueryWorker = class(TThread)
  private
    type
      TSplitSqlStatement = record
        SqlText: string;
        TrimStartLine: Integer; // Baris awal (1-based) setelah Trim (termasuk komentar awal)
        StartLine: Integer;     // Baris awal (1-based) token SQL pertama
        EndLine: Integer;       // Baris akhir (1-based) token SQL terakhir
      end;
      TSplitSqlStatementArray = array of TSplitSqlStatement;
  private
    FWorkId: Int64;
    FConn: IDbConnection;
    FSql: string;
    FMode: TQueryWorkMode;
    FStopOnError: Boolean;
    FRecordHistory: Boolean;
    FPlayAudio: Boolean;
    FCancelFlag: LongInt;
    FOnCompleted: TQueryCompletedEvent;
    FResult: TQueryWorkResult;

    procedure DoNotifyCompleted;
    procedure SaveHistoryEntry;
    procedure TriggerAudioFeedback;
    procedure AppendResultSet(AStmtIndex: Integer; const ASql: string;
      const ARS: IDbResultSet; AAffected: Int64; AElapsedMs: Double);
    procedure ExecuteMultiStatement(const AStmts: TSplitSqlStatementArray;
      AStopOnError: Boolean);
    class function SplitSqlStatements(const ASql: string): TSplitSqlStatementArray;
    class function ExtractRelativeErrorLine(const AErrMsg: string): Integer;
    class function MakeSqlPreview(const ASql: string;
      AMaxLen: Integer = 96): string;
  protected
    procedure Execute; override;
  public
    constructor Create(const AConn: IDbConnection; const ASql: string;
      AMode: TQueryWorkMode; AOnCompleted: TQueryCompletedEvent;
      AWorkId: Int64 = 0; AStopOnError: Boolean = True;
      ARecordHistory: Boolean = True; APlayAudio: Boolean = True);

    // Pembatalan aman dari Main Thread (memanggil CancelCurrentQuery pada driver)
    procedure CancelExecution;
    function IsCancelRequested: Boolean; inline;

    // Factory ringkas untuk langsung menjalankan worker di background
    class function RunQuery(const AConn: IDbConnection; const ASql: string;
      AOnCompleted: TQueryCompletedEvent; AWorkId: Int64 = 0;
      ARecordHistory: Boolean = True; APlayAudio: Boolean = True): TQueryWorker;
    class function RunNonQuery(const AConn: IDbConnection; const ASql: string;
      AOnCompleted: TQueryCompletedEvent; AWorkId: Int64 = 0;
      ARecordHistory: Boolean = True; APlayAudio: Boolean = True): TQueryWorker;
    class function RunScript(const AConn: IDbConnection; const ASql: string;
      AOnCompleted: TQueryCompletedEvent; AStopOnError: Boolean = True;
      AWorkId: Int64 = 0; ARecordHistory: Boolean = True;
      APlayAudio: Boolean = True): TQueryWorker;

    property WorkId: Int64 read FWorkId;
    property Mode: TQueryWorkMode read FMode;
  end;

implementation

var
  GNextWorkId: Int64 = 0;

function NextWorkId: Int64; inline;
begin
  Result := InterlockedIncrement64(GNextWorkId);
end;

{ TQueryWorker }

constructor TQueryWorker.Create(const AConn: IDbConnection; const ASql: string;
  AMode: TQueryWorkMode; AOnCompleted: TQueryCompletedEvent; AWorkId: Int64;
  AStopOnError: Boolean; ARecordHistory: Boolean; APlayAudio: Boolean);
begin
  inherited Create(True);
  FreeOnTerminate := True;

  if AWorkId > 0 then
    FWorkId := AWorkId
  else
    FWorkId := NextWorkId;

  FConn          := AConn;
  FSql           := ASql;
  FMode          := AMode;
  FStopOnError   := AStopOnError;
  FRecordHistory := ARecordHistory;
  FPlayAudio     := APlayAudio;
  FOnCompleted   := AOnCompleted;
  FCancelFlag    := 0;

  FResult := Default(TQueryWorkResult);
  FResult.WorkId  := FWorkId;
  FResult.Mode    := FMode;
  FResult.SqlText := FSql;
end;

procedure TQueryWorker.CancelExecution;
begin
  if InterlockedExchange(FCancelFlag, 1) = 0 then
  begin
    Terminate;
    if (FConn <> nil) and FConn.IsConnected then
    begin
      try
        FConn.CancelCurrentQuery;
      except
        // Abaikan error pembatalan jika koneksi sudah tertutup
      end;
    end;
  end;
end;

function TQueryWorker.IsCancelRequested: Boolean; inline;
begin
  Result := (InterlockedCompareExchange(FCancelFlag, 0, 0) <> 0) or Terminated;
end;

class function TQueryWorker.MakeSqlPreview(const ASql: string;
  AMaxLen: Integer): string;
var
  I, Len, OutLen: SizeInt;
  Ch: AnsiChar;
  PrevSpace: Boolean;
begin
  Len := Length(ASql);
  if Len = 0 then
    Exit('');

  if AMaxLen < 16 then
    AMaxLen := 16;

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

class function TQueryWorker.ExtractRelativeErrorLine(
  const AErrMsg: string): Integer;
var
  U: string;
  I, Len, P: SizeInt;
  Val: Integer;

  function TryReadDigitsAt(APos: SizeInt; out ANum: Integer): Boolean;
  var
    K, N: SizeInt;
  begin
    Result := False;
    ANum := 0;
    K := APos;
    while (K <= Len) and (U[K] in [' ', #9]) do
      Inc(K);
    if (K > Len) or not (U[K] in ['0'..'9']) then
      Exit;

    N := 0;
    while (K <= Len) and (U[K] in ['0'..'9']) do
    begin
      if N < 1000000 then
        N := (N * 10) + (Ord(U[K]) - Ord('0'));
      Inc(K);
    end;

    if N > 0 then
    begin
      ANum := Integer(N);
      Result := True;
    end;
  end;

begin
  Result := 0;
  if AErrMsg = '' then
    Exit;

  U := UpperCase(AErrMsg);
  Len := Length(U);

  // 1. Pola MySQL / MariaDB: "... at line N"
  P := Pos('AT LINE ', U);
  if P > 0 then
  begin
    if TryReadDigitsAt(P + 8, Val) then
      Exit(Val);
  end;

  // 2. Pola PostgreSQL / umum: "LINE N:" atau "\nLINE N "
  I := 1;
  while I <= Len - 4 do
  begin
    if (U[I] = 'L') and (U[I + 1] = 'I') and (U[I + 2] = 'N') and
       (U[I + 3] = 'E') and (U[I + 4] in [' ', #9]) then
    begin
      if (I = 1) or not (U[I - 1] in ['A'..'Z', '0'..'9', '_']) then
      begin
        if TryReadDigitsAt(I + 5, Val) then
          Exit(Val);
      end;
    end;
    Inc(I);
  end;
end;

class function TQueryWorker.SplitSqlStatements(
  const ASql: string): TSplitSqlStatementArray;
var
  I, Len, StartPos, Count, Cap: SizeInt;
  CurLine, FirstNonWsLine, CodeStartLine, CodeEndLine: Integer;
  Ch, QuoteCh: AnsiChar;
  Piece: string;
  HasCode: Boolean;

  procedure AdvanceNewLine; inline;
  begin
    Inc(CurLine);
    if (ASql[I] = #13) and (I < Len) and (ASql[I + 1] = #10) then
      Inc(I);
  end;

  procedure MarkCodePos; inline;
  begin
    if FirstNonWsLine = 0 then
      FirstNonWsLine := CurLine;
    if not HasCode then
    begin
      HasCode := True;
      CodeStartLine := CurLine;
    end;
    CodeEndLine := CurLine;
  end;

  procedure PushPiece(AFrom, ATo: SizeInt);
  begin
    if (not HasCode) or (ATo < AFrom) then
      Exit;
    Piece := Trim(Copy(ASql, AFrom, ATo - AFrom + 1));
    if Piece = '' then
      Exit;
    if Count >= Cap then
    begin
      if Cap = 0 then Cap := 4 else Cap := Cap * 2;
      SetLength(Result, Cap);
    end;
    Result[Count].SqlText       := Piece;
    Result[Count].TrimStartLine := FirstNonWsLine;
    Result[Count].StartLine     := CodeStartLine;
    Result[Count].EndLine       := CodeEndLine;
    Inc(Count);
  end;

begin
  Result := nil;
  Len := Length(ASql);
  if Len = 0 then
    Exit;

  Count := 0;
  Cap := 0;
  StartPos := 1;
  CurLine := 1;
  FirstNonWsLine := 0;
  CodeStartLine := 0;
  CodeEndLine := 0;
  HasCode := False;
  I := 1;

  while I <= Len do
  begin
    Ch := ASql[I];

    // Baris baru
    if Ch in [#10, #13] then
    begin
      AdvanceNewLine;
      Inc(I);
      Continue;
    end;

    // Spasi & tab
    if Ch in [' ', #9] then
    begin
      Inc(I);
      Continue;
    end;

    // String literal / quoted identifier
    if Ch in ['''', '"', '`'] then
    begin
      MarkCodePos;
      QuoteCh := Ch;
      Inc(I);
      while I <= Len do
      begin
        if ASql[I] in [#10, #13] then
        begin
          AdvanceNewLine;
          Inc(I);
          Continue;
        end;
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
      CodeEndLine := CurLine;
      Continue;
    end;

    // Komentar baris -- ...
    if (Ch = '-') and (I < Len) and (ASql[I + 1] = '-') then
    begin
      if FirstNonWsLine = 0 then
        FirstNonWsLine := CurLine;
      Inc(I, 2);
      while (I <= Len) and not (ASql[I] in [#10, #13]) do
        Inc(I);
      Continue;
    end;

    // Komentar blok /* ... */
    if (Ch = '/') and (I < Len) and (ASql[I + 1] = '*') then
    begin
      if FirstNonWsLine = 0 then
        FirstNonWsLine := CurLine;
      Inc(I, 2);
      while I <= Len do
      begin
        if ASql[I] in [#10, #13] then
        begin
          AdvanceNewLine;
          Inc(I);
          Continue;
        end;
        if (ASql[I] = '*') and (I < Len) and (ASql[I + 1] = '/') then
        begin
          Inc(I, 2);
          Break;
        end;
        Inc(I);
      end;
      Continue;
    end;

    // Pemisah statement ';'
    if Ch = ';' then
    begin
      PushPiece(StartPos, I - 1);
      StartPos := I + 1;
      FirstNonWsLine := 0;
      CodeStartLine := 0;
      CodeEndLine := 0;
      HasCode := False;
      Inc(I);
      Continue;
    end;

    MarkCodePos;
    Inc(I);
  end;

  if StartPos <= Len then
    PushPiece(StartPos, Len);

  SetLength(Result, Count);
end;

procedure TQueryWorker.AppendResultSet(AStmtIndex: Integer; const ASql: string;
  const ARS: IDbResultSet; AAffected: Int64; AElapsedMs: Double);
var
  Idx: SizeInt;
begin
  if (ARS = nil) or (ARS.GetFieldCount <= 0) then
    Exit;

  Idx := Length(FResult.ResultSets);
  if Idx >= MAX_MULTI_RESULT_TABS then
    Exit;

  SetLength(FResult.ResultSets, Idx + 1);
  FResult.ResultSets[Idx].StatementIndex := AStmtIndex;
  FResult.ResultSets[Idx].Title          := Format('Hasil #%d', [Idx + 1]);
  FResult.ResultSets[Idx].SqlPreview     := MakeSqlPreview(ASql, 80);
  FResult.ResultSets[Idx].ResultSet      := ARS;
  FResult.ResultSets[Idx].AffectedRows   := AAffected;
  FResult.ResultSets[Idx].ElapsedMs      := AElapsedMs;

  if FResult.ResultSet = nil then
    FResult.ResultSet := ARS;
end;

procedure TQueryWorker.ExecuteMultiStatement(
  const AStmts: TSplitSqlStatementArray; AStopOnError: Boolean);
var
  I, TotalCount, RelLine, ErrLine: Integer;
  StmtSql: string;
  RS: IDbResultSet;
  Affected: Int64;
  Elapsed: Double;

  procedure RecordStmtError(const AMsg: string; AErrCode: Integer;
    const ASqlState: string);
  begin
    FResult.ScriptReport.Items[I].Success      := False;
    FResult.ScriptReport.Items[I].ErrorMessage := AMsg;
    Inc(FResult.ScriptReport.FailedCount);

    RelLine := ExtractRelativeErrorLine(AMsg);
    if RelLine > 0 then
    begin
      ErrLine := AStmts[I].TrimStartLine + RelLine - 1;
      if (AStmts[I].EndLine > 0) and (ErrLine > AStmts[I].EndLine) then
        ErrLine := AStmts[I].EndLine;
    end
    else
      ErrLine := AStmts[I].StartLine;

    if FResult.ScriptReport.FirstErrorLine = 0 then
      FResult.ScriptReport.FirstErrorLine := ErrLine;

    if FResult.ErrorMessage = '' then
    begin
      FResult.ErrorCode    := AErrCode;
      FResult.SqlState     := ASqlState;
      FResult.ErrorMessage := AMsg;
      FResult.ErrorLine    := ErrLine;
      if RelLine > 0 then
        FResult.ErrorEndLine := ErrLine
      else
        FResult.ErrorEndLine := AStmts[I].EndLine;
    end;
  end;

begin
  TotalCount := Length(AStmts);
  FResult.ScriptReport := Default(TScriptExecutionReport);
  FResult.ScriptReport.TotalStatements := TotalCount;
  SetLength(FResult.ScriptReport.Items, TotalCount);

  for I := 0 to TotalCount - 1 do
  begin
    if IsCancelRequested then
    begin
      FResult.Cancelled := True;
      SetLength(FResult.ScriptReport.Items, I);
      FResult.ScriptReport.TotalStatements := I;
      Break;
    end;

    StmtSql  := AStmts[I].SqlText;
    Affected := 0;
    Elapsed  := 0.0;
    RS       := nil;

    FResult.ScriptReport.Items[I].StatementIndex := I + 1;
    FResult.ScriptReport.Items[I].StartLine      := AStmts[I].StartLine;
    FResult.ScriptReport.Items[I].EndLine        := AStmts[I].EndLine;
    FResult.ScriptReport.Items[I].SqlPreview     := MakeSqlPreview(StmtSql);

    try
      RS := FConn.ExecuteQuery(StmtSql, Affected, Elapsed);
      FResult.ScriptReport.Items[I].Success      := True;
      FResult.ScriptReport.Items[I].ElapsedMs    := Elapsed;
      FResult.ScriptReport.TotalElapsedMs        := FResult.ScriptReport.TotalElapsedMs + Elapsed;
      Inc(FResult.ScriptReport.SucceededCount);

      if (RS <> nil) and (RS.GetFieldCount > 0) then
      begin
        FResult.ScriptReport.Items[I].AffectedRows := RS.GetRowCount;
        AppendResultSet(I + 1, StmtSql, RS, RS.GetRowCount, Elapsed);
      end
      else
      begin
        FResult.ScriptReport.Items[I].AffectedRows := Affected;
        Inc(FResult.AffectedRows, Affected);
      end;
    except
      on E: EDbException do
      begin
        RecordStmtError(E.Message, E.ErrorCode, E.SqlState);
        if AStopOnError then
        begin
          FResult.ScriptReport.AbortedOnError := True;
          SetLength(FResult.ScriptReport.Items, I + 1);
          FResult.ScriptReport.TotalStatements := I + 1;
          Break;
        end;
      end;
      on E: Exception do
      begin
        RecordStmtError(E.Message, 0, '');
        if AStopOnError then
        begin
          FResult.ScriptReport.AbortedOnError := True;
          SetLength(FResult.ScriptReport.Items, I + 1);
          FResult.ScriptReport.TotalStatements := I + 1;
          Break;
        end;
      end;
    end;
  end;

  FResult.ElapsedMs := FResult.ScriptReport.TotalElapsedMs;
  FResult.Success   := (FResult.ScriptReport.FailedCount = 0) and (not FResult.Cancelled);
end;

procedure TQueryWorker.SaveHistoryEntry;
var
  Hist: TQueryHistoryItem;
  Prof: TConnProfile;
  HistId, RowTotal: Int64;
  I: Integer;
begin
  if (not FRecordHistory) or (FConn = nil) or (Trim(FSql) = '') then
    Exit;

  try
    Prof := FConn.GetProfile;
    Hist := Default(TQueryHistoryItem);
    Hist.ConnectionId := Prof.Id;
    Hist.DatabaseName := FConn.GetCurrentDatabase;
    Hist.SqlText      := FSql;
    Hist.ElapsedMs    := FResult.ElapsedMs;

    if (FResult.AffectedRows > 0) or (Length(FResult.ResultSets) = 0) then
      Hist.AffectedRows := FResult.AffectedRows
    else
    begin
      RowTotal := 0;
      for I := 0 to High(FResult.ResultSets) do
        if FResult.ResultSets[I].ResultSet <> nil then
          Inc(RowTotal, FResult.ResultSets[I].ResultSet.GetRowCount);
      Hist.AffectedRows := RowTotal;
    end;

    Hist.Success      := FResult.Success;
    Hist.ErrorMessage := FResult.ErrorMessage;

    HistId := WorkspaceStore.AddQueryHistory(Hist);
    // Pangkas riwayat lama secara berkala agar ukuran workspace.db tetap ringan
    if (HistId > 0) and ((HistId mod 50) = 0) then
      WorkspaceStore.PruneQueryHistory(MAX_QUERY_HISTORY_ITEMS);
  except
    // Kegagalan pencatatan riwayat tidak boleh menggagalkan hasil query
  end;
end;

procedure TQueryWorker.TriggerAudioFeedback;
begin
  if not FPlayAudio then
    Exit;

  if FResult.Success then
    AudioMgr.PlayQueryDone
  else if not FResult.Cancelled then
    AudioMgr.PlayQueryError;
end;

procedure TQueryWorker.DoNotifyCompleted;
begin
  if Assigned(FOnCompleted) then
    FOnCompleted(FResult);
end;

procedure TQueryWorker.Execute;
var
  Affected: Int64;
  Elapsed: Double;
  Stmts: TSplitSqlStatementArray;
  RelLine: Integer;

  procedure AssignSingleErrorLine(const AMsg: string);
  begin
    RelLine := ExtractRelativeErrorLine(AMsg);
    if RelLine > 0 then
    begin
      FResult.ErrorLine    := RelLine;
      FResult.ErrorEndLine := RelLine;
    end
    else if Length(Stmts) > 0 then
    begin
      FResult.ErrorLine    := Stmts[0].StartLine;
      FResult.ErrorEndLine := Stmts[0].EndLine;
    end
    else
    begin
      FResult.ErrorLine    := 1;
      FResult.ErrorEndLine := 1;
    end;
  end;

begin
  Affected := 0;
  Elapsed  := 0.0;
  Stmts    := nil;

  try
    if FConn = nil then
      raise EDbException.CreateDb('Objek koneksi tidak valid (nil).');

    if not FConn.IsConnected then
      raise EDbException.CreateDb('Koneksi database belum terhubung.');

    case FMode of
      qwmQuery:
        begin
          Stmts := SplitSqlStatements(FSql);
          if Length(Stmts) > 1 then
            ExecuteMultiStatement(Stmts, True)
          else
          begin
            FResult.ResultSet    := FConn.ExecuteQuery(FSql, Affected, Elapsed);
            FResult.AffectedRows := Affected;
            FResult.ElapsedMs    := Elapsed;
            FResult.Success      := True;
            if (FResult.ResultSet <> nil) and (FResult.ResultSet.GetFieldCount > 0) then
              AppendResultSet(1, FSql, FResult.ResultSet, FResult.ResultSet.GetRowCount, Elapsed);
          end;
        end;

      qwmNonQuery:
        begin
          Stmts := SplitSqlStatements(FSql);
          FResult.AffectedRows := FConn.ExecuteNonQuery(FSql, Elapsed);
          FResult.ElapsedMs    := Elapsed;
          FResult.Success      := True;
        end;

      qwmScript:
        begin
          Stmts := SplitSqlStatements(FSql);
          if Length(Stmts) > 0 then
            ExecuteMultiStatement(Stmts, FStopOnError)
          else
            FResult.Success := True;
        end;
    end;

    if IsCancelRequested then
    begin
      FResult.Cancelled := True;
      if not FResult.Success then
        FResult.ErrorMessage := 'Eksekusi kueri dibatalkan oleh pengguna.';
    end;
  except
    on E: EDbException do
    begin
      FResult.Success      := False;
      FResult.Cancelled    := IsCancelRequested;
      FResult.ErrorCode    := E.ErrorCode;
      FResult.SqlState     := E.SqlState;
      FResult.ErrorMessage := E.Message;
      AssignSingleErrorLine(E.Message);
    end;
    on E: Exception do
    begin
      FResult.Success      := False;
      FResult.Cancelled    := IsCancelRequested;
      FResult.ErrorMessage := E.Message;
      AssignSingleErrorLine(E.Message);
    end;
  end;

  if FConn <> nil then
  begin
    try
      FResult.ServerMessages := FConn.PopServerMessages;
    except
      FResult.ServerMessages := nil;
    end;
  end;

  SaveHistoryEntry;
  TriggerAudioFeedback;

  if Assigned(FOnCompleted) then
    Synchronize(@DoNotifyCompleted);
end;

class function TQueryWorker.RunQuery(const AConn: IDbConnection;
  const ASql: string; AOnCompleted: TQueryCompletedEvent; AWorkId: Int64;
  ARecordHistory: Boolean; APlayAudio: Boolean): TQueryWorker;
begin
  Result := TQueryWorker.Create(
    AConn, ASql, qwmQuery, AOnCompleted, AWorkId, True, ARecordHistory, APlayAudio
  );
  Result.Start;
end;

class function TQueryWorker.RunNonQuery(const AConn: IDbConnection;
  const ASql: string; AOnCompleted: TQueryCompletedEvent; AWorkId: Int64;
  ARecordHistory: Boolean; APlayAudio: Boolean): TQueryWorker;
begin
  Result := TQueryWorker.Create(
    AConn, ASql, qwmNonQuery, AOnCompleted, AWorkId, True, ARecordHistory, APlayAudio
  );
  Result.Start;
end;

class function TQueryWorker.RunScript(const AConn: IDbConnection;
  const ASql: string; AOnCompleted: TQueryCompletedEvent;
  AStopOnError: Boolean; AWorkId: Int64; ARecordHistory: Boolean;
  APlayAudio: Boolean): TQueryWorker;
begin
  Result := TQueryWorker.Create(
    AConn, ASql, qwmScript, AOnCompleted, AWorkId, AStopOnError, ARecordHistory, APlayAudio
  );
  Result.Start;
end;

end.
