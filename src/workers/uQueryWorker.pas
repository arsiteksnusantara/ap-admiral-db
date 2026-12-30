unit uQueryWorker;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Windows,
  uDbTypes, uDbInterfaces, uWorkspaceStore, uAudioManager;

type
  TQueryWorkMode = (
    qwmQuery,
    qwmNonQuery,
    qwmScript
  );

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
    ScriptReport: TScriptExecutionReport;
    AffectedRows: Int64;
    ElapsedMs: Double;
    ErrorCode: Integer;
    SqlState: string;
    ErrorMessage: string;
    ServerMessages: TStringArray;
  end;

  TQueryCompletedEvent = procedure(const AResult: TQueryWorkResult) of object;

  // =========================================================================
  // WORKER THREAD EKSEKUSI SQL NON-BLOCKING (PURE FPC, ZERO LCL, WIN64)
  // Menjalankan query di background agar UI tetap responsif & dapat dibatalkan
  // =========================================================================
  TQueryWorker = class(TThread)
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

procedure TQueryWorker.SaveHistoryEntry;
var
  Hist: TQueryHistoryItem;
  Prof: TConnProfile;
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
    Hist.AffectedRows := FResult.AffectedRows;
    Hist.Success      := FResult.Success;
    Hist.ErrorMessage := FResult.ErrorMessage;
    WorkspaceStore.AddQueryHistory(Hist);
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
  I: Integer;
begin
  Affected := 0;
  Elapsed  := 0.0;

  try
    if FConn = nil then
      raise EDbException.CreateDb('Objek koneksi tidak valid (nil).');

    if not FConn.IsConnected then
      raise EDbException.CreateDb('Koneksi database belum terhubung.');

    case FMode of
      qwmQuery:
        begin
          FResult.ResultSet    := FConn.ExecuteQuery(FSql, Affected, Elapsed);
          FResult.AffectedRows := Affected;
          FResult.ElapsedMs    := Elapsed;
          FResult.Success      := True;
        end;

      qwmNonQuery:
        begin
          FResult.AffectedRows := FConn.ExecuteNonQuery(FSql, Elapsed);
          FResult.ElapsedMs    := Elapsed;
          FResult.Success      := True;
        end;

      qwmScript:
        begin
          FResult.ScriptReport := FConn.ExecuteScript(FSql, FStopOnError);
          FResult.ElapsedMs    := FResult.ScriptReport.TotalElapsedMs;
          Affected := 0;
          for I := 0 to High(FResult.ScriptReport.Items) do
            if FResult.ScriptReport.Items[I].Success then
              Inc(Affected, FResult.ScriptReport.Items[I].AffectedRows);
          FResult.AffectedRows := Affected;
          FResult.Success      := (FResult.ScriptReport.FailedCount = 0);
          if (not FResult.Success) and (Length(FResult.ScriptReport.Items) > 0) then
          begin
            for I := 0 to High(FResult.ScriptReport.Items) do
              if not FResult.ScriptReport.Items[I].Success then
              begin
                FResult.ErrorMessage := FResult.ScriptReport.Items[I].ErrorMessage;
                Break;
              end;
          end;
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
    end;
    on E: Exception do
    begin
      FResult.Success      := False;
      FResult.Cancelled    := IsCancelRequested;
      FResult.ErrorMessage := E.Message;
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

