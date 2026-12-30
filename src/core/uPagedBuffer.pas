unit uPagedBuffer;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, uAppConstants, uDbTypes, uDbInterfaces;

type
  // Metadata kolom ringkas untuk penyimpanan hasil query
  TBufferColumnInfo = record
    Name: string;
    RawTypeName: string;
    FieldType: TDbFieldType;
  end;

  // Representasi satu sel memori-efisien (zero heap alloc untuk NULL)
  PBufferCell = ^TBufferCell;
  TBufferCell = record
    IsNull: Boolean;
    IsBinary: Boolean;
    TextVal: string;
    BlobVal: TBytes;
  end;

  // Blok chunk tetap (512 baris) untuk menghindari realokasi array besar
  TBufferChunk = record
    Cells: array of TBufferCell;
  end;

  // =========================================================================
  // PENYIMPAN RESULT SET BERTAHAP (CHUNKED FLAT BUFFER) - PURE FPC, WIN64
  // Dioptimasi untuk Virtual Grid (O(1) random access via bit-shift)
  // =========================================================================
  TPagedResultSet = class(TInterfacedObject, IDbResultSet)
  private const
    CHUNK_SHIFT = 9;                       // 2^9 = 512 baris per chunk
    CHUNK_SIZE  = 1 shl CHUNK_SHIFT;
    CHUNK_MASK  = CHUNK_SIZE - 1;
  private
    FColumns: array of TBufferColumnInfo;
    FFieldCount: Integer;
    FChunks: array of TBufferChunk;
    FChunkCount: Integer;
    FRowCount: Int64;
    FMaxBufferRows: Int64;
    FTruncated: Boolean;

    // Metadata paginasi untuk bar status grid (Page X of Y | Rows A-B)
    FPageSize: Integer;
    FCurrentPage: Int64;
    FTotalServerRows: Int64; // -1 jika total baris server belum dihitung
    FHasMoreRows: Boolean;

    procedure EnsureChunkForRow(ARow: Int64);
    function GetCellPtr(ARow: Int64; ACol: Integer): PBufferCell; inline;
  public
    constructor Create(AMaxBufferRows: Int64 = DEFAULT_MAX_BUFFER_ROWS;
      APageSize: Integer = DEFAULT_PAGE_SIZE);
    destructor Destroy; override;

    // Definisi kolom sebelum mengisi baris
    procedure ReserveColumns(ACount: Integer);
    function AddColumn(const AName, ARawTypeName: string;
      AFieldType: TDbFieldType = ftString): Integer;
    procedure SetColumn(AIndex: Integer; const AName, ARawTypeName: string;
      AFieldType: TDbFieldType);

    // Pengisian data langsung dari C-API driver (minim salinan memori)
    function AppendRow: Int64; // Mengembalikan -1 jika batas MaxBufferRows tercapai
    procedure SetCellNull(ARow: Int64; ACol: Integer); inline;
    procedure SetCellString(ARow: Int64; ACol: Integer; const AValue: string); inline;
    procedure SetCellPChar(ARow: Int64; ACol: Integer; AData: PAnsiChar;
      ALen: SizeInt);
    procedure SetCellBytes(ARow: Int64; ACol: Integer; AData: Pointer;
      ALen: SizeInt);

    // Muat data secara streaming dari IDbRowStream hingga batas AMaxRows
    function LoadFromStream(const AStream: IDbRowStream;
      AMaxRows: Int64 = -1): Int64;

    // Reset baris tanpa menghapus definisi kolom (untuk perpindahan halaman)
    procedure ClearRows;

    // Informasi paginasi siap pakai untuk GUI
    procedure SetPaginationInfo(ACurrentPage, ATotalServerRows: Int64;
      AHasMoreRows: Boolean);
    function GetTotalPages: Int64;
    function GetDisplayStartRow: Int64;
    function GetDisplayEndRow: Int64;

    // Implementasi IDbResultSet
    function GetFieldCount: Integer;
    function GetFieldName(AIndex: Integer): string;
    function GetFieldType(AIndex: Integer): TDbFieldType;
    function GetRawFieldType(AIndex: Integer): string;
    function GetRowCount: Int64;
    function IsNull(ARow: Int64; ACol: Integer): Boolean;
    function GetString(ARow: Int64; ACol: Integer): string;
    function GetBytes(ARow: Int64; ACol: Integer): TBytes;
    procedure Clear;

    property MaxBufferRows: Int64 read FMaxBufferRows write FMaxBufferRows;
    property IsTruncated: Boolean read FTruncated;
    property PageSize: Integer read FPageSize write FPageSize;
    property CurrentPage: Int64 read FCurrentPage write FCurrentPage;
    property TotalServerRows: Int64 read FTotalServerRows write FTotalServerRows;
    property HasMoreRows: Boolean read FHasMoreRows write FHasMoreRows;
  end;

implementation

{ TPagedResultSet }

constructor TPagedResultSet.Create(AMaxBufferRows: Int64; APageSize: Integer);
begin
  inherited Create;
  if AMaxBufferRows > 0 then
    FMaxBufferRows := AMaxBufferRows
  else
    FMaxBufferRows := DEFAULT_MAX_BUFFER_ROWS;

  if APageSize > 0 then
    FPageSize := APageSize
  else
    FPageSize := DEFAULT_PAGE_SIZE;

  FFieldCount := 0;
  FChunkCount := 0;
  FRowCount := 0;
  FTruncated := False;
  FCurrentPage := 1;
  FTotalServerRows := -1;
  FHasMoreRows := False;
end;

destructor TPagedResultSet.Destroy;
begin
  Clear;
  inherited Destroy;
end;

procedure TPagedResultSet.EnsureChunkForRow(ARow: Int64);
var
  NeededChunk, NewCap: Integer;
begin
  NeededChunk := Integer(ARow shr CHUNK_SHIFT);
  if NeededChunk < FChunkCount then
    Exit;

  // Pertumbuhan kapasitas geometris untuk pointer array chunk
  if NeededChunk >= Length(FChunks) then
  begin
    NewCap := Length(FChunks) * 2;
    if NewCap < 4 then
      NewCap := 4;
    if NewCap <= NeededChunk then
      NewCap := NeededChunk + 4;
    SetLength(FChunks, NewCap);
  end;

  while FChunkCount <= NeededChunk do
  begin
    SetLength(FChunks[FChunkCount].Cells, CHUNK_SIZE * FFieldCount);
    Inc(FChunkCount);
  end;
end;

function TPagedResultSet.GetCellPtr(ARow: Int64; ACol: Integer): PBufferCell; inline;
var
  ChunkIdx: SizeInt;
  CellOffset: SizeInt;
begin
  if (ARow < 0) or (ARow >= FRowCount) or (ACol < 0) or (ACol >= FFieldCount) then
    Exit(nil);

  ChunkIdx := SizeInt(ARow shr CHUNK_SHIFT);
  CellOffset := (SizeInt(ARow and CHUNK_MASK) * FFieldCount) + ACol;
  Result := @FChunks[ChunkIdx].Cells[CellOffset];
end;

procedure TPagedResultSet.ReserveColumns(ACount: Integer);
begin
  Clear;
  if ACount > 0 then
  begin
    SetLength(FColumns, ACount);
    FFieldCount := ACount;
  end;
end;

function TPagedResultSet.AddColumn(const AName, ARawTypeName: string;
  AFieldType: TDbFieldType): Integer;
begin
  Result := FFieldCount;
  Inc(FFieldCount);
  SetLength(FColumns, FFieldCount);
  FColumns[Result].Name := AName;
  FColumns[Result].RawTypeName := ARawTypeName;
  FColumns[Result].FieldType := AFieldType;
end;

procedure TPagedResultSet.SetColumn(AIndex: Integer; const AName,
  ARawTypeName: string; AFieldType: TDbFieldType);
begin
  if (AIndex < 0) or (AIndex >= FFieldCount) then
    Exit;
  FColumns[AIndex].Name := AName;
  FColumns[AIndex].RawTypeName := ARawTypeName;
  FColumns[AIndex].FieldType := AFieldType;
end;

function TPagedResultSet.AppendRow: Int64;
begin
  if FFieldCount <= 0 then
    Exit(-1);

  if (FMaxBufferRows > 0) and (FRowCount >= FMaxBufferRows) then
  begin
    FTruncated := True;
    FHasMoreRows := True;
    Exit(-1);
  end;

  Result := FRowCount;
  EnsureChunkForRow(Result);
  Inc(FRowCount);
end;

procedure TPagedResultSet.SetCellNull(ARow: Int64; ACol: Integer); inline;
var
  Cell: PBufferCell;
begin
  Cell := GetCellPtr(ARow, ACol);
  if Cell <> nil then
  begin
    Cell^.IsNull := True;
    Cell^.IsBinary := False;
    Cell^.TextVal := '';
    Cell^.BlobVal := nil;
  end;
end;

procedure TPagedResultSet.SetCellString(ARow: Int64; ACol: Integer;
  const AValue: string); inline;
var
  Cell: PBufferCell;
begin
  Cell := GetCellPtr(ARow, ACol);
  if Cell <> nil then
  begin
    Cell^.IsNull := False;
    Cell^.IsBinary := False;
    Cell^.TextVal := AValue;
    Cell^.BlobVal := nil;
  end;
end;

procedure TPagedResultSet.SetCellPChar(ARow: Int64; ACol: Integer;
  AData: PAnsiChar; ALen: SizeInt);
var
  Cell: PBufferCell;
begin
  Cell := GetCellPtr(ARow, ACol);
  if Cell = nil then
    Exit;

  if AData = nil then
  begin
    Cell^.IsNull := True;
    Cell^.IsBinary := False;
    Cell^.TextVal := '';
    Cell^.BlobVal := nil;
    Exit;
  end;

  Cell^.IsNull := False;
  Cell^.IsBinary := False;
  Cell^.BlobVal := nil;
  if ALen > 0 then
    SetString(Cell^.TextVal, AData, ALen)
  else
    Cell^.TextVal := '';
end;

procedure TPagedResultSet.SetCellBytes(ARow: Int64; ACol: Integer;
  AData: Pointer; ALen: SizeInt);
var
  Cell: PBufferCell;
begin
  Cell := GetCellPtr(ARow, ACol);
  if Cell = nil then
    Exit;

  if AData = nil then
  begin
    Cell^.IsNull := True;
    Cell^.IsBinary := False;
    Cell^.TextVal := '';
    Cell^.BlobVal := nil;
    Exit;
  end;

  Cell^.IsNull := False;
  Cell^.IsBinary := True;
  Cell^.TextVal := '';
  if ALen > 0 then
  begin
    SetLength(Cell^.BlobVal, ALen);
    Move(AData^, Cell^.BlobVal[0], ALen);
  end
  else
    Cell^.BlobVal := nil;
end;

function TPagedResultSet.LoadFromStream(const AStream: IDbRowStream;
  AMaxRows: Int64): Int64;
var
  ColCount, C: Integer;
  RowIdx, LimitRows: Int64;
  ColType: TDbFieldType;
  RawBytes: TBytes;
begin
  Result := 0;
  Clear;
  if AStream = nil then
    Exit;

  ColCount := AStream.GetFieldCount;
  if ColCount <= 0 then
    Exit;

  ReserveColumns(ColCount);
  for C := 0 to ColCount - 1 do
    SetColumn(C, AStream.GetFieldName(C), '', AStream.GetFieldType(C));

  if AMaxRows > 0 then
    LimitRows := AMaxRows
  else
    LimitRows := FMaxBufferRows;

  while AStream.NextRow do
  begin
    if (LimitRows > 0) and (Result >= LimitRows) then
    begin
      FTruncated := True;
      FHasMoreRows := True;
      Break;
    end;

    RowIdx := AppendRow;
    if RowIdx < 0 then
      Break;

    for C := 0 to ColCount - 1 do
    begin
      if AStream.IsNull(C) then
        SetCellNull(RowIdx, C)
      else
      begin
        ColType := FColumns[C].FieldType;
        if ColType = ftBlob then
        begin
          RawBytes := AStream.GetBytes(C);
          if Length(RawBytes) > 0 then
            SetCellBytes(RowIdx, C, @RawBytes[0], Length(RawBytes))
          else
            SetCellBytes(RowIdx, C, Pointer(1), 0);
        end
        else
          SetCellString(RowIdx, C, AStream.GetString(C));
      end;
    end;

    Inc(Result);
  end;
end;

procedure TPagedResultSet.ClearRows;
var
  I: Integer;
begin
  for I := 0 to FChunkCount - 1 do
    FChunks[I].Cells := nil;
  FChunks := nil;
  FChunkCount := 0;
  FRowCount := 0;
  FTruncated := False;
  FHasMoreRows := False;
end;

procedure TPagedResultSet.SetPaginationInfo(ACurrentPage,
  ATotalServerRows: Int64; AHasMoreRows: Boolean);
begin
  if ACurrentPage >= 1 then
    FCurrentPage := ACurrentPage
  else
    FCurrentPage := 1;
  FTotalServerRows := ATotalServerRows;
  FHasMoreRows := AHasMoreRows;
end;

function TPagedResultSet.GetTotalPages: Int64;
begin
  if FPageSize <= 0 then
    Exit(1);

  if FTotalServerRows >= 0 then
  begin
    Result := (FTotalServerRows + FPageSize - 1) div FPageSize;
    if Result < 1 then
      Result := 1;
  end
  else
  begin
    if FHasMoreRows then
      Result := FCurrentPage + 1
    else
      Result := FCurrentPage;
  end;
end;

function TPagedResultSet.GetDisplayStartRow: Int64;
begin
  if FRowCount = 0 then
    Result := 0
  else
    Result := ((FCurrentPage - 1) * FPageSize) + 1;
end;

function TPagedResultSet.GetDisplayEndRow: Int64;
begin
  if FRowCount = 0 then
    Result := 0
  else
    Result := GetDisplayStartRow + FRowCount - 1;
end;

function TPagedResultSet.GetFieldCount: Integer;
begin
  Result := FFieldCount;
end;

function TPagedResultSet.GetFieldName(AIndex: Integer): string;
begin
  if (AIndex >= 0) and (AIndex < FFieldCount) then
    Result := FColumns[AIndex].Name
  else
    Result := '';
end;

function TPagedResultSet.GetFieldType(AIndex: Integer): TDbFieldType;
begin
  if (AIndex >= 0) and (AIndex < FFieldCount) then
    Result := FColumns[AIndex].FieldType
  else
    Result := ftUnknown;
end;

function TPagedResultSet.GetRawFieldType(AIndex: Integer): string;
begin
  if (AIndex >= 0) and (AIndex < FFieldCount) then
    Result := FColumns[AIndex].RawTypeName
  else
    Result := '';
end;

function TPagedResultSet.GetRowCount: Int64;
begin
  Result := FRowCount;
end;

function TPagedResultSet.IsNull(ARow: Int64; ACol: Integer): Boolean;
var
  Cell: PBufferCell;
begin
  Cell := GetCellPtr(ARow, ACol);
  Result := (Cell = nil) or Cell^.IsNull;
end;

function TPagedResultSet.GetString(ARow: Int64; ACol: Integer): string;
var
  Cell: PBufferCell;
begin
  Cell := GetCellPtr(ARow, ACol);
  if (Cell = nil) or Cell^.IsNull then
    Exit('');

  if Cell^.IsBinary then
    Result := Format('<BLOB: %d B>', [Length(Cell^.BlobVal)])
  else
    Result := Cell^.TextVal;
end;

function TPagedResultSet.GetBytes(ARow: Int64; ACol: Integer): TBytes;
var
  Cell: PBufferCell;
  Len: SizeInt;
begin
  Result := nil;
  Cell := GetCellPtr(ARow, ACol);
  if (Cell = nil) or Cell^.IsNull then
    Exit;

  if Cell^.IsBinary then
    Result := Cell^.BlobVal
  else
  begin
    Len := Length(Cell^.TextVal);
    if Len > 0 then
    begin
      SetLength(Result, Len);
      Move(Cell^.TextVal[1], Result[0], Len);
    end;
  end;
end;

procedure TPagedResultSet.Clear;
begin
  ClearRows;
  FColumns := nil;
  FFieldCount := 0;
  FCurrentPage := 1;
  FTotalServerRows := -1;
end;

end.

