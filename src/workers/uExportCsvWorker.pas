unit uExportCsvWorker;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Windows,
  uDbTypes, uDbInterfaces, uAudioManager;

type
  TCsvExportOptions = record
    FilePath: string;
    Delimiter: AnsiChar;
    QuoteChar: AnsiChar;
    IncludeHeader: Boolean;
    IncludeUtf8Bom: Boolean;
    NullText: string;
    LineBreak: string;
    ProgressIntervalRows: Int64;
    PlayAudioOnFinish: Boolean;
  end;

  TExportCsvResult = record
    Success: Boolean;
    Cancelled: Boolean;
    FilePath: string;
    RowsExported: Int64;
    BytesWritten: Int64;
    ElapsedMs: Double;
    ErrorMessage: string;
  end;

  TExportCsvProgressEvent = procedure(ARowsExported, ABytesWritten: Int64) of object;
  TExportCsvCompletedEvent = procedure(const AResult: TExportCsvResult) of object;

  // =========================================================================
  // WORKER STREAMING EKSPOR CSV (PURE FPC, ZERO LCL, 64KB BUFFERED I/O)
  // Mendukung ekspor langsung dari IDbRowStream (O(1) RAM) atau IDbResultSet
  // =========================================================================
  TExportCsvWorker = class(TThread)
  private const
    WRITE_BUF_SIZE = 65536; // 64 KB buffer tulis untuk meminimalkan syscall I/O
  private
    FConn: IDbConnection;
    FSql: string;
    FResultSet: IDbResultSet;
    FOptions: TCsvExportOptions;
    FCancelFlag: LongInt;
    FOnProgress: TExportCsvProgressEvent;
    FOnCompleted: TExportCsvCompletedEvent;
    FResult: TExportCsvResult;

    FFileStream: TFileStream;
    FWriteBuf: array[0..WRITE_BUF_SIZE - 1] of Byte;
    FBufPos: SizeInt;
    FBytesWritten: Int64;
    FLastProgressRows: Int64;
    FQpcFreq: Int64;

    function NowTicks: Int64; inline;
    function TicksToMs(AStartTicks: Int64): Double; inline;
    procedure FlushBuffer;
    procedure WriteRaw(AData: Pointer; ALen: SizeInt); inline;
    procedure WriteByte(B: Byte); inline;
    procedure WriteStr(const S: string); inline;
    procedure WriteCsvField(const AValue: string);
    procedure ExportFromStream;
    procedure ExportFromResultSet;
    procedure DoNotifyProgress;
    procedure DoNotifyCompleted;
    procedure TriggerAudioFeedback;
  protected
    procedure Execute; override;
  public
    class function DefaultOptions(const AFilePath: string): TCsvExportOptions;

    constructor CreateFromQuery(const AConn: IDbConnection; const ASql: string;
      const AOptions: TCsvExportOptions;
      AOnCompleted: TExportCsvCompletedEvent;
      AOnProgress: TExportCsvProgressEvent = nil);

    constructor CreateFromResultSet(const AResultSet: IDbResultSet;
      const AOptions: TCsvExportOptions;
      AOnCompleted: TExportCsvCompletedEvent;
      AOnProgress: TExportCsvProgressEvent = nil);

    procedure CancelExport;
    function IsCancelRequested: Boolean; inline;

    class function RunFromQuery(const AConn: IDbConnection; const ASql: string;
      const AOptions: TCsvExportOptions;
      AOnCompleted: TExportCsvCompletedEvent;
      AOnProgress: TExportCsvProgressEvent = nil): TExportCsvWorker;

    class function RunFromResultSet(const AResultSet: IDbResultSet;
      const AOptions: TCsvExportOptions;
      AOnCompleted: TExportCsvCompletedEvent;
      AOnProgress: TExportCsvProgressEvent = nil): TExportCsvWorker;
  end;

implementation

const
  UTF8_BOM: array[0..2] of Byte = ($EF, $BB, $BF);

{ TExportCsvWorker }

class function TExportCsvWorker.DefaultOptions(
  const AFilePath: string): TCsvExportOptions;
begin
  Result := Default(TCsvExportOptions);
  Result.FilePath             := AFilePath;
  Result.Delimiter            := ',';
  Result.QuoteChar            := '"';
  Result.IncludeHeader        := True;
  Result.IncludeUtf8Bom       := True;
  Result.NullText             := '';
  Result.LineBreak            := #13#10;
  Result.ProgressIntervalRows := 2000;
  Result.PlayAudioOnFinish    := True;
end;

constructor TExportCsvWorker.CreateFromQuery(const AConn: IDbConnection;
  const ASql: string; const AOptions: TCsvExportOptions;
  AOnCompleted: TExportCsvCompletedEvent; AOnProgress: TExportCsvProgressEvent);
begin
  inherited Create(True);
  FreeOnTerminate := True;
  FConn           := AConn;
  FSql            := ASql;
  FResultSet      := nil;
  FOptions        := AOptions;
  FOnCompleted    := AOnCompleted;
  FOnProgress     := AOnProgress;
  FCancelFlag     := 0;
  FBufPos         := 0;
  FBytesWritten   := 0;
  FFileStream     := nil;

  if FOptions.Delimiter = #0 then
    FOptions.Delimiter := ',';
  if FOptions.QuoteChar = #0 then
    FOptions.QuoteChar := '"';
  if FOptions.LineBreak = '' then
    FOptions.LineBreak := #13#10;
  if FOptions.ProgressIntervalRows <= 0 then
    FOptions.ProgressIntervalRows := 2000;

  if not QueryPerformanceFrequency(FQpcFreq) then
    FQpcFreq := 1000;

  FResult := Default(TExportCsvResult);
  FResult.FilePath := FOptions.FilePath;
end;

constructor TExportCsvWorker.CreateFromResultSet(
  const AResultSet: IDbResultSet; const AOptions: TCsvExportOptions;
  AOnCompleted: TExportCsvCompletedEvent; AOnProgress: TExportCsvProgressEvent);
begin
  CreateFromQuery(nil, '', AOptions, AOnCompleted, AOnProgress);
  FResultSet := AResultSet;
end;

function TExportCsvWorker.NowTicks: Int64; inline;
begin
  QueryPerformanceCounter(Result);
end;

function TExportCsvWorker.TicksToMs(AStartTicks: Int64): Double; inline;
var
  EndTicks: Int64;
begin
  QueryPerformanceCounter(EndTicks);
  if FQpcFreq > 0 then
    Result := ((EndTicks - AStartTicks) * 1000.0) / FQpcFreq
  else
    Result := 0.0;
end;

procedure TExportCsvWorker.CancelExport;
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

function TExportCsvWorker.IsCancelRequested: Boolean; inline;
begin
  Result := (InterlockedCompareExchange(FCancelFlag, 0, 0) <> 0) or Terminated;
end;

procedure TExportCsvWorker.FlushBuffer;
begin
  if (FBufPos > 0) and (FFileStream <> nil) then
  begin
    FFileStream.WriteBuffer(FWriteBuf[0], FBufPos);
    Inc(FBytesWritten, FBufPos);
    FBufPos := 0;
  end;
end;

procedure TExportCsvWorker.WriteRaw(AData: Pointer; ALen: SizeInt); inline;
begin
  if ALen <= 0 then
    Exit;

  if FBufPos + ALen <= WRITE_BUF_SIZE then
  begin
    Move(AData^, FWriteBuf[FBufPos], ALen);
    Inc(FBufPos, ALen);
  end
  else
  begin
    FlushBuffer;
    if ALen >= WRITE_BUF_SIZE then
    begin
      FFileStream.WriteBuffer(AData^, ALen);
      Inc(FBytesWritten, ALen);
    end
    else
    begin
      Move(AData^, FWriteBuf[0], ALen);
      FBufPos := ALen;
    end;
  end;
end;

procedure TExportCsvWorker.WriteByte(B: Byte); inline;
begin
  if FBufPos >= WRITE_BUF_SIZE then
    FlushBuffer;
  FWriteBuf[FBufPos] := B;
  Inc(FBufPos);
end;

procedure TExportCsvWorker.WriteStr(const S: string); inline;
begin
  if S <> '' then
    WriteRaw(Pointer(S), Length(S));
end;

procedure TExportCsvWorker.WriteCsvField(const AValue: string);
var
  P, EndP, SegStart: PAnsiChar;
  Len: SizeInt;
  NeedQuote: Boolean;
  DelimCh, QuoteCh: AnsiChar;
begin
  Len := Length(AValue);
  if Len = 0 then
    Exit;

  DelimCh := FOptions.Delimiter;
  QuoteCh := FOptions.QuoteChar;
  P := PAnsiChar(AValue);
  EndP := P + Len;
  NeedQuote := False;

  while P < EndP do
  begin
    if (P^ = DelimCh) or (P^ = QuoteCh) or (P^ = #10) or (P^ = #13) then
    begin
      NeedQuote := True;
      Break;
    end;
    Inc(P);
  end;

  if not NeedQuote then
  begin
    WriteRaw(PAnsiChar(AValue), Len);
    Exit;
  end;

  // Escaping RFC 4180 per segmen tanpa alokasi string sementara
  WriteByte(Byte(QuoteCh));
  P := PAnsiChar(AValue);
  SegStart := P;
  while P < EndP do
  begin
    if P^ = QuoteCh then
    begin
      if P > SegStart then
        WriteRaw(SegStart, P - SegStart);
      WriteByte(Byte(QuoteCh));
      WriteByte(Byte(QuoteCh));
      Inc(P);
      SegStart := P;
    end
    else
      Inc(P);
  end;
  if P > SegStart then
    WriteRaw(SegStart, P - SegStart);
  WriteByte(Byte(QuoteCh));
end;

procedure TExportCsvWorker.DoNotifyProgress;
begin
  if Assigned(FOnProgress) then
    FOnProgress(FLastProgressRows, FBytesWritten + FBufPos);
end;

procedure TExportCsvWorker.DoNotifyCompleted;
begin
  if Assigned(FOnCompleted) then
    FOnCompleted(FResult);
end;

procedure TExportCsvWorker.TriggerAudioFeedback;
begin
  if not FOptions.PlayAudioOnFinish then
    Exit;

  if FResult.Success then
    AudioMgr.PlayQueryDone
  else if not FResult.Cancelled then
    AudioMgr.PlayQueryError;
end;

procedure TExportCsvWorker.ExportFromStream;
var
  Stream: IDbRowStream;
  ColCount, C: Integer;
  RowCount: Int64;
  DelimByte: Byte;
begin
  if (FConn = nil) or (not FConn.IsConnected) then
    raise EDbException.CreateDb('Koneksi database tidak aktif untuk ekspor CSV.');

  Stream := FConn.OpenRowStream(FSql);
  if Stream = nil then
    raise EDbException.CreateDb('Gagal membuka row stream untuk ekspor CSV.');

  try
    ColCount := Stream.GetFieldCount;
    if ColCount <= 0 then
      Exit;

    DelimByte := Byte(FOptions.Delimiter);

    if FOptions.IncludeHeader then
    begin
      for C := 0 to ColCount - 1 do
      begin
        if C > 0 then
          WriteByte(DelimByte);
        WriteCsvField(Stream.GetFieldName(C));
      end;
      WriteStr(FOptions.LineBreak);
    end;

    RowCount := 0;
    while Stream.NextRow do
    begin
      if IsCancelRequested then
      begin
        FResult.Cancelled := True;
        Break;
      end;

      for C := 0 to ColCount - 1 do
      begin
        if C > 0 then
          WriteByte(DelimByte);
        if Stream.IsNull(C) then
          WriteCsvField(FOptions.NullText)
        else
          WriteCsvField(Stream.GetString(C));
      end;
      WriteStr(FOptions.LineBreak);
      Inc(RowCount);

      if Assigned(FOnProgress) and ((RowCount mod FOptions.ProgressIntervalRows) = 0) then
      begin
        FLastProgressRows := RowCount;
        Synchronize(@DoNotifyProgress);
      end;
    end;

    FResult.RowsExported := RowCount;
  finally
    Stream.Close;
  end;
end;

procedure TExportCsvWorker.ExportFromResultSet;
var
  ColCount, C: Integer;
  TotalRows, R: Int64;
  DelimByte: Byte;
begin
  if FResultSet = nil then
    raise EDbException.CreateDb('ResultSet sumber kosong (nil).');

  ColCount := FResultSet.GetFieldCount;
  if ColCount <= 0 then
    Exit;

  DelimByte := Byte(FOptions.Delimiter);

  if FOptions.IncludeHeader then
  begin
    for C := 0 to ColCount - 1 do
    begin
      if C > 0 then
        WriteByte(DelimByte);
      WriteCsvField(FResultSet.GetFieldName(C));
    end;
    WriteStr(FOptions.LineBreak);
  end;

  TotalRows := FResultSet.GetRowCount;
  for R := 0 to TotalRows - 1 do
  begin
    if IsCancelRequested then
    begin
      FResult.Cancelled := True;
      Break;
    end;

    for C := 0 to ColCount - 1 do
    begin
      if C > 0 then
        WriteByte(DelimByte);
      if FResultSet.IsNull(R, C) then
        WriteCsvField(FOptions.NullText)
      else
        WriteCsvField(FResultSet.GetString(R, C));
    end;
    WriteStr(FOptions.LineBreak);
    FResult.RowsExported := R + 1;

    if Assigned(FOnProgress) and (((R + 1) mod FOptions.ProgressIntervalRows) = 0) then
    begin
      FLastProgressRows := R + 1;
      Synchronize(@DoNotifyProgress);
    end;
  end;
end;

procedure TExportCsvWorker.Execute;
var
  StartTicks: Int64;
  DirPath: string;
begin
  StartTicks := NowTicks;
  try
    if Trim(FOptions.FilePath) = '' then
      raise Exception.Create('Path file tujuan CSV kosong.');

    DirPath := ExtractFilePath(FOptions.FilePath);
    if DirPath <> '' then
      ForceDirectories(DirPath);

    FFileStream := TFileStream.Create(FOptions.FilePath, fmCreate or fmShareDenyWrite);
    try
      if FOptions.IncludeUtf8Bom then
        WriteRaw(@UTF8_BOM[0], SizeOf(UTF8_BOM));

      if FResultSet <> nil then
        ExportFromResultSet
      else
        ExportFromStream;

      FlushBuffer;
    finally
      FreeAndNil(FFileStream);
    end;

    FResult.BytesWritten := FBytesWritten;
    FResult.ElapsedMs    := TicksToMs(StartTicks);
    FResult.Success      := not FResult.Cancelled;
    if FResult.Cancelled then
      FResult.ErrorMessage := 'Ekspor CSV dibatalkan oleh pengguna.';
  except
    on E: Exception do
    begin
      FreeAndNil(FFileStream);
      FResult.Success      := False;
      FResult.Cancelled    := IsCancelRequested;
      FResult.BytesWritten := FBytesWritten;
      FResult.ElapsedMs    := TicksToMs(StartTicks);
      FResult.ErrorMessage := E.Message;
    end;
  end;

  TriggerAudioFeedback;

  if Assigned(FOnCompleted) then
    Synchronize(@DoNotifyCompleted);
end;

class function TExportCsvWorker.RunFromQuery(const AConn: IDbConnection;
  const ASql: string; const AOptions: TCsvExportOptions;
  AOnCompleted: TExportCsvCompletedEvent;
  AOnProgress: TExportCsvProgressEvent): TExportCsvWorker;
begin
  Result := TExportCsvWorker.CreateFromQuery(
    AConn, ASql, AOptions, AOnCompleted, AOnProgress
  );
  Result.Start;
end;

class function TExportCsvWorker.RunFromResultSet(
  const AResultSet: IDbResultSet; const AOptions: TCsvExportOptions;
  AOnCompleted: TExportCsvCompletedEvent;
  AOnProgress: TExportCsvProgressEvent): TExportCsvWorker;
begin
  Result := TExportCsvWorker.CreateFromResultSet(
    AResultSet, AOptions, AOnCompleted, AOnProgress
  );
  Result.Start;
end;

end.

