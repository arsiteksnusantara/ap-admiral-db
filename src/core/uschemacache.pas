unit uSchemacache;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Windows,
  uAppConstants, uDbTypes;

type
  TAutoCompleteKind = (
    ackKeyword,
    ackSchema,
    ackTable,
    ackView,
    ackColumn,
    ackFunction
  );

  TAutoCompleteItem = record
    Kind: TAutoCompleteKind;
    Name: string;
    Detail: string;      // Tipe data kolom, nama skema, atau label jenis
    OwnerTable: string;  // Nama tabel/view pemilik kolom (jika ackColumn)
  end;
  TAutoCompleteItemArray = array of TAutoCompleteItem;

  // =========================================================================
  // CACHE METADATA SKEMA PER KONEKSI (THREAD-SAFE, PURE FPC, ZERO LCL)
  // Diisi oleh Object Explorer & lazy column loader untuk SQL Autocomplete
  // =========================================================================
  TSchemaCache = class
  private
    type
      TCachedTableEntry = record
        Schema: string;
        Name: string;
        IsView: Boolean;
        ColumnsLoaded: Boolean;
        Columns: TColumnMetaArray;
      end;

      TCachedFuncEntry = record
        Schema: string;
        Name: string;
      end;

      TCachedConnData = record
        ConnId: string;
        Schemas: TStringArray;
        Tables: array of TCachedTableEntry;
        Functions: array of TCachedFuncEntry;
      end;
  private
    FLock: TRTLCriticalSection;
    FConns: array of TCachedConnData;

    function FindConnIndex(const AConnId: string): Integer;
    function EnsureConnIndex(const AConnId: string): Integer;
    function FindTableIndex(AConnIdx: Integer; const ASchema,
      ATable: string): Integer;
    class function MatchesPrefix(const AText, APrefixUpper: string): Boolean; inline;
    class function MakeColDetail(const ACol: TColumnMeta;
      const AOwnerTable: string = ''): string;
    class procedure PushItem(var AItems: TAutoCompleteItemArray;
      var ACount, ACap: Integer; AMaxItems: Integer;
      AKind: TAutoCompleteKind; const AName, ADetail, AOwnerTable: string);
  public
    constructor Create;
    destructor Destroy; override;

    procedure ClearConnection(const AConnId: string);
    procedure ClearAll;

    // Pengisian cache dari Object Explorer / Driver
    procedure SetSchemas(const AConnId: string; const ASchemas: TStringArray);
    procedure SetTables(const AConnId, ASchema: string;
      const ANames: TStringArray; AIsView: Boolean = False);
    procedure SetTableMetas(const AConnId, ASchema: string;
      const AMetas: TTableMetaArray);
    procedure SetFunctions(const AConnId, ASchema: string;
      const AFuncs: TStringArray);
    procedure SetTableColumns(const AConnId, ASchema, ATable: string;
      const ACols: TColumnMetaArray);

    // Pemeriksaan & pembacaan cache
    function HasTableColumns(const AConnId, ASchema, ATable: string): Boolean;
    function FindTableSchema(const AConnId, ATable: string;
      const APreferredSchema: string = ''): string;
    function GetTableColumns(const AConnId, ASchema,
      ATable: string): TColumnMetaArray;

    // Kueri saran autocomplete (mendukung qualifier "tabel." atau "skema.")
    function QuerySuggestions(const AConnId, ADefaultSchema, AQualifier,
      APrefix: string; AIncludeKeywords: Boolean = True;
      AMaxItems: Integer = MAX_AUTOCOMPLETE_ITEMS): TAutoCompleteItemArray;

    class function KindToTag(AKind: TAutoCompleteKind): string; inline;
  end;

// Akses singleton global
function SchemaCache: TSchemaCache;

implementation

const
  SQL_AUTOCOMPLETE_KEYWORDS: array[0..67] of string = (
    'SELECT', 'FROM', 'WHERE', 'INSERT', 'INTO', 'VALUES', 'UPDATE', 'SET',
    'DELETE', 'CREATE', 'ALTER', 'DROP', 'TABLE', 'VIEW', 'INDEX', 'TRIGGER',
    'JOIN', 'INNER', 'LEFT', 'RIGHT', 'FULL', 'OUTER', 'CROSS', 'ON', 'USING',
    'GROUP', 'BY', 'HAVING', 'ORDER', 'ASC', 'DESC', 'LIMIT', 'OFFSET', 'FETCH',
    'DISTINCT', 'AS', 'AND', 'OR', 'NOT', 'IN', 'IS', 'NULL', 'LIKE', 'ILIKE',
    'BETWEEN', 'EXISTS', 'CASE', 'WHEN', 'THEN', 'ELSE', 'END', 'UNION', 'ALL',
    'WITH', 'RECURSIVE', 'BEGIN', 'COMMIT', 'ROLLBACK', 'EXPLAIN', 'ANALYZE',
    'COUNT', 'SUM', 'AVG', 'MIN', 'MAX', 'COALESCE', 'CAST', 'CURRENT_TIMESTAMP'
  );

var
  GSchemaCache: TSchemaCache = nil;

function SchemaCache: TSchemaCache;
begin
  if GSchemaCache = nil then
    GSchemaCache := TSchemaCache.Create;
  Result := GSchemaCache;
end;

{ TSchemaCache }

constructor TSchemaCache.Create;
begin
  inherited Create;
  InitCriticalSection(FLock);
  FConns := nil;
end;

destructor TSchemaCache.Destroy;
begin
  ClearAll;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

class function TSchemaCache.KindToTag(AKind: TAutoCompleteKind): string; inline;
begin
  case AKind of
    ackKeyword:  Result := 'KW';
    ackSchema:   Result := 'SCH';
    ackTable:    Result := 'TBL';
    ackView:     Result := 'VIEW';
    ackColumn:   Result := 'COL';
    ackFunction: Result := 'FN';
  else
    Result := '';
  end;
end;

class function TSchemaCache.MatchesPrefix(const AText,
  APrefixUpper: string): Boolean; inline;
var
  I, PLen: SizeInt;
  C: AnsiChar;
begin
  PLen := Length(APrefixUpper);
  if PLen = 0 then
    Exit(True);
  if Length(AText) < PLen then
    Exit(False);

  for I := 1 to PLen do
  begin
    C := AText[I];
    if (C >= 'a') and (C <= 'z') then
      C := AnsiChar(Ord(C) - 32);
    if C <> APrefixUpper[I] then
      Exit(False);
  end;
  Result := True;
end;

class function TSchemaCache.MakeColDetail(const ACol: TColumnMeta;
  const AOwnerTable: string): string;
begin
  Result := ACol.RawTypeName;
  if ACol.IsPrimaryKey then
  begin
    if Result <> '' then
      Result := 'PK ' + Result
    else
      Result := 'PK';
  end;
  if AOwnerTable <> '' then
  begin
    if Result <> '' then
      Result := AOwnerTable + ' (' + Result + ')'
    else
      Result := AOwnerTable;
  end;
end;

class procedure TSchemaCache.PushItem(var AItems: TAutoCompleteItemArray;
  var ACount, ACap: Integer; AMaxItems: Integer; AKind: TAutoCompleteKind;
  const AName, ADetail, AOwnerTable: string);
begin
  if (ACount >= AMaxItems) or (AName = '') then
    Exit;

  if ACount >= ACap then
  begin
    if ACap = 0 then ACap := 32 else ACap := ACap * 2;
    if ACap > AMaxItems then
      ACap := AMaxItems;
    SetLength(AItems, ACap);
  end;

  AItems[ACount].Kind       := AKind;
  AItems[ACount].Name       := AName;
  AItems[ACount].Detail     := ADetail;
  AItems[ACount].OwnerTable := AOwnerTable;
  Inc(ACount);
end;

function TSchemaCache.FindConnIndex(const AConnId: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  if AConnId = '' then
    Exit;
  for I := 0 to High(FConns) do
    if SameText(FConns[I].ConnId, AConnId) then
      Exit(I);
end;

function TSchemaCache.EnsureConnIndex(const AConnId: string): Integer;
begin
  Result := FindConnIndex(AConnId);
  if Result >= 0 then
    Exit;

  Result := Length(FConns);
  SetLength(FConns, Result + 1);
  FConns[Result] := Default(TCachedConnData);
  FConns[Result].ConnId := AConnId;
end;

function TSchemaCache.FindTableIndex(AConnIdx: Integer; const ASchema,
  ATable: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  if (AConnIdx < 0) or (AConnIdx >= Length(FConns)) or (ATable = '') then
    Exit;

  // Prioritaskan kecocokan tepat (schema + table)
  for I := 0 to High(FConns[AConnIdx].Tables) do
  begin
    if SameText(FConns[AConnIdx].Tables[I].Name, ATable) and
       ((ASchema = '') or SameText(FConns[AConnIdx].Tables[I].Schema, ASchema)) then
      Exit(I);
  end;

  // Fallback: cari nama tabel di skema mana saja
  if ASchema <> '' then
  begin
    for I := 0 to High(FConns[AConnIdx].Tables) do
      if SameText(FConns[AConnIdx].Tables[I].Name, ATable) then
        Exit(I);
  end;
end;

procedure TSchemaCache.ClearConnection(const AConnId: string);
var
  Idx, LastIdx: Integer;
begin
  if Trim(AConnId) = '' then
    Exit;

  EnterCriticalSection(FLock);
  try
    Idx := FindConnIndex(AConnId);
    if Idx < 0 then
      Exit;

    LastIdx := High(FConns);
    if Idx < LastIdx then
      FConns[Idx] := FConns[LastIdx];
    SetLength(FConns, LastIdx);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TSchemaCache.ClearAll;
begin
  EnterCriticalSection(FLock);
  try
    FConns := nil;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TSchemaCache.SetSchemas(const AConnId: string;
  const ASchemas: TStringArray);
var
  Idx: Integer;
begin
  if Trim(AConnId) = '' then
    Exit;

  EnterCriticalSection(FLock);
  try
    Idx := EnsureConnIndex(AConnId);
    FConns[Idx].Schemas := Copy(ASchemas);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TSchemaCache.SetTables(const AConnId, ASchema: string;
  const ANames: TStringArray; AIsView: Boolean);
var
  Idx, I, OldIdx, WritePos, NewLen: Integer;
  OldTables, NextTables: array of TCachedTableEntry;
  CleanSchema, CleanName: string;
begin
  if Trim(AConnId) = '' then
    Exit;

  CleanSchema := Trim(ASchema);
  EnterCriticalSection(FLock);
  try
    Idx := EnsureConnIndex(AConnId);
    OldTables := FConns[Idx].Tables;

    // Hitung entri dari skema/jenis lain yang tetap dipertahankan
    NewLen := Length(ANames);
    for I := 0 to High(OldTables) do
      if (not SameText(OldTables[I].Schema, CleanSchema)) or
         (OldTables[I].IsView <> AIsView) then
        Inc(NewLen);

    SetLength(NextTables, NewLen);
    WritePos := 0;

    // Salin entri skema/jenis lain
    for I := 0 to High(OldTables) do
    begin
      if (not SameText(OldTables[I].Schema, CleanSchema)) or
         (OldTables[I].IsView <> AIsView) then
      begin
        NextTables[WritePos] := OldTables[I];
        Inc(WritePos);
      end;
    end;

    // Masukkan entri baru sambil mempertahankan cache kolom jika tabel sudah ada
    for I := 0 to High(ANames) do
    begin
      CleanName := Trim(ANames[I]);
      if CleanName = '' then
        Continue;

      NextTables[WritePos] := Default(TCachedTableEntry);
      NextTables[WritePos].Schema := CleanSchema;
      NextTables[WritePos].Name   := CleanName;
      NextTables[WritePos].IsView := AIsView;

      for OldIdx := 0 to High(OldTables) do
      begin
        if SameText(OldTables[OldIdx].Schema, CleanSchema) and
           SameText(OldTables[OldIdx].Name, CleanName) and
           (OldTables[OldIdx].IsView = AIsView) then
        begin
          NextTables[WritePos].ColumnsLoaded := OldTables[OldIdx].ColumnsLoaded;
          NextTables[WritePos].Columns       := OldTables[OldIdx].Columns;
          Break;
        end;
      end;
      Inc(WritePos);
    end;

    SetLength(NextTables, WritePos);
    FConns[Idx].Tables := NextTables;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TSchemaCache.SetTableMetas(const AConnId, ASchema: string;
  const AMetas: TTableMetaArray);
var
  TableNames, ViewNames: TStringArray;
  TCount, VCount, I: Integer;
begin
  if Trim(AConnId) = '' then
    Exit;

  SetLength(TableNames, Length(AMetas));
  SetLength(ViewNames, Length(AMetas));
  TCount := 0;
  VCount := 0;

  for I := 0 to High(AMetas) do
  begin
    if AMetas[I].IsView then
    begin
      ViewNames[VCount] := AMetas[I].Name;
      Inc(VCount);
    end
    else
    begin
      TableNames[TCount] := AMetas[I].Name;
      Inc(TCount);
    end;
  end;

  SetLength(TableNames, TCount);
  SetLength(ViewNames, VCount);

  if TCount > 0 then
    SetTables(AConnId, ASchema, TableNames, False);
  if VCount > 0 then
    SetTables(AConnId, ASchema, ViewNames, True);
end;

procedure TSchemaCache.SetFunctions(const AConnId, ASchema: string;
  const AFuncs: TStringArray);
var
  Idx, I, WritePos, NewLen: Integer;
  OldFuncs, NextFuncs: array of TCachedFuncEntry;
  CleanSchema, CleanName: string;
begin
  if Trim(AConnId) = '' then
    Exit;

  CleanSchema := Trim(ASchema);
  EnterCriticalSection(FLock);
  try
    Idx := EnsureConnIndex(AConnId);
    OldFuncs := FConns[Idx].Functions;

    NewLen := Length(AFuncs);
    for I := 0 to High(OldFuncs) do
      if not SameText(OldFuncs[I].Schema, CleanSchema) then
        Inc(NewLen);

    SetLength(NextFuncs, NewLen);
    WritePos := 0;

    for I := 0 to High(OldFuncs) do
      if not SameText(OldFuncs[I].Schema, CleanSchema) then
      begin
        NextFuncs[WritePos] := OldFuncs[I];
        Inc(WritePos);
      end;

    for I := 0 to High(AFuncs) do
    begin
      CleanName := Trim(AFuncs[I]);
      if CleanName = '' then
        Continue;
      NextFuncs[WritePos].Schema := CleanSchema;
      NextFuncs[WritePos].Name   := CleanName;
      Inc(WritePos);
    end;

    SetLength(NextFuncs, WritePos);
    FConns[Idx].Functions := NextFuncs;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TSchemaCache.SetTableColumns(const AConnId, ASchema, ATable: string;
  const ACols: TColumnMetaArray);
var
  ConnIdx, TblIdx: Integer;
  CleanSchema, CleanTable: string;
begin
  CleanTable := Trim(ATable);
  if (Trim(AConnId) = '') or (CleanTable = '') then
    Exit;

  CleanSchema := Trim(ASchema);
  EnterCriticalSection(FLock);
  try
    ConnIdx := EnsureConnIndex(AConnId);
    TblIdx := FindTableIndex(ConnIdx, CleanSchema, CleanTable);
    if TblIdx < 0 then
    begin
      TblIdx := Length(FConns[ConnIdx].Tables);
      SetLength(FConns[ConnIdx].Tables, TblIdx + 1);
      FConns[ConnIdx].Tables[TblIdx] := Default(TCachedTableEntry);
      FConns[ConnIdx].Tables[TblIdx].Schema := CleanSchema;
      FConns[ConnIdx].Tables[TblIdx].Name   := CleanTable;
      FConns[ConnIdx].Tables[TblIdx].IsView := False;
    end;

    FConns[ConnIdx].Tables[TblIdx].Columns       := Copy(ACols);
    FConns[ConnIdx].Tables[TblIdx].ColumnsLoaded := True;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TSchemaCache.HasTableColumns(const AConnId, ASchema,
  ATable: string): Boolean;
var
  ConnIdx, TblIdx: Integer;
begin
  Result := False;
  if (Trim(AConnId) = '') or (Trim(ATable) = '') then
    Exit;

  EnterCriticalSection(FLock);
  try
    ConnIdx := FindConnIndex(AConnId);
    if ConnIdx < 0 then
      Exit;
    TblIdx := FindTableIndex(ConnIdx, Trim(ASchema), Trim(ATable));
    if TblIdx >= 0 then
      Result := FConns[ConnIdx].Tables[TblIdx].ColumnsLoaded;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TSchemaCache.FindTableSchema(const AConnId, ATable: string;
  const APreferredSchema: string): string;
var
  ConnIdx, TblIdx: Integer;
begin
  Result := '';
  if (Trim(AConnId) = '') or (Trim(ATable) = '') then
    Exit;

  EnterCriticalSection(FLock);
  try
    ConnIdx := FindConnIndex(AConnId);
    if ConnIdx < 0 then
      Exit;
    TblIdx := FindTableIndex(ConnIdx, Trim(APreferredSchema), Trim(ATable));
    if TblIdx >= 0 then
      Result := FConns[ConnIdx].Tables[TblIdx].Schema;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TSchemaCache.GetTableColumns(const AConnId, ASchema,
  ATable: string): TColumnMetaArray;
var
  ConnIdx, TblIdx: Integer;
begin
  Result := nil;
  if (Trim(AConnId) = '') or (Trim(ATable) = '') then
    Exit;

  EnterCriticalSection(FLock);
  try
    ConnIdx := FindConnIndex(AConnId);
    if ConnIdx < 0 then
      Exit;
    TblIdx := FindTableIndex(ConnIdx, Trim(ASchema), Trim(ATable));
    if (TblIdx >= 0) and FConns[ConnIdx].Tables[TblIdx].ColumnsLoaded then
      Result := Copy(FConns[ConnIdx].Tables[TblIdx].Columns);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TSchemaCache.QuerySuggestions(const AConnId, ADefaultSchema,
  AQualifier, APrefix: string; AIncludeKeywords: Boolean;
  AMaxItems: Integer): TAutoCompleteItemArray;
var
  ConnIdx, TblIdx, I, J, Count, Cap: Integer;
  PrefixUpper, CleanQual, CleanSchema: string;
  IsSchemaQual: Boolean;
begin
  Result := nil;
  if AMaxItems <= 0 then
    AMaxItems := MAX_AUTOCOMPLETE_ITEMS;

  PrefixUpper := UpperCase(Trim(APrefix));
  CleanQual   := Trim(AQualifier);
  CleanSchema := Trim(ADefaultSchema);
  Count := 0;
  Cap   := 0;

  EnterCriticalSection(FLock);
  try
    ConnIdx := FindConnIndex(AConnId);

    // 1. Jika ada qualifier (mis. "orders." atau "public.")
    if CleanQual <> '' then
    begin
      if ConnIdx < 0 then
        Exit;

      // Cek apakah qualifier adalah nama tabel/view -> tampilkan daftar kolomnya
      TblIdx := FindTableIndex(ConnIdx, CleanSchema, CleanQual);
      if TblIdx >= 0 then
      begin
        for I := 0 to High(FConns[ConnIdx].Tables[TblIdx].Columns) do
        begin
          if MatchesPrefix(FConns[ConnIdx].Tables[TblIdx].Columns[I].Name, PrefixUpper) then
            PushItem(
              Result, Count, Cap, AMaxItems, ackColumn,
              FConns[ConnIdx].Tables[TblIdx].Columns[I].Name,
              MakeColDetail(FConns[ConnIdx].Tables[TblIdx].Columns[I]),
              FConns[ConnIdx].Tables[TblIdx].Name
            );
        end;
        SetLength(Result, Count);
        Exit;
      end;

      // Cek apakah qualifier adalah nama skema -> tampilkan tabel, view, fungsi pada skema tersebut
      IsSchemaQual := False;
      for I := 0 to High(FConns[ConnIdx].Schemas) do
        if SameText(FConns[ConnIdx].Schemas[I], CleanQual) then
        begin
          IsSchemaQual := True;
          Break;
        end;

      if IsSchemaQual then
      begin
        for I := 0 to High(FConns[ConnIdx].Tables) do
          if SameText(FConns[ConnIdx].Tables[I].Schema, CleanQual) and
             MatchesPrefix(FConns[ConnIdx].Tables[I].Name, PrefixUpper) then
          begin
            if FConns[ConnIdx].Tables[I].IsView then
              PushItem(Result, Count, Cap, AMaxItems, ackView,
                FConns[ConnIdx].Tables[I].Name, CleanQual, '')
            else
              PushItem(Result, Count, Cap, AMaxItems, ackTable,
                FConns[ConnIdx].Tables[I].Name, CleanQual, '');
          end;

        for I := 0 to High(FConns[ConnIdx].Functions) do
          if SameText(FConns[ConnIdx].Functions[I].Schema, CleanQual) and
             MatchesPrefix(FConns[ConnIdx].Functions[I].Name, PrefixUpper) then
            PushItem(Result, Count, Cap, AMaxItems, ackFunction,
              FConns[ConnIdx].Functions[I].Name, CleanQual, '');
      end;

      SetLength(Result, Count);
      Exit;
    end;

    // 2. Tanpa qualifier: gabungkan Tabel, View, Kolom ter-cache, Skema, Fungsi, lalu Keyword
    if ConnIdx >= 0 then
    begin
      // Tabel & View
      for I := 0 to High(FConns[ConnIdx].Tables) do
      begin
        if MatchesPrefix(FConns[ConnIdx].Tables[I].Name, PrefixUpper) then
        begin
          if FConns[ConnIdx].Tables[I].IsView then
            PushItem(Result, Count, Cap, AMaxItems, ackView,
              FConns[ConnIdx].Tables[I].Name, FConns[ConnIdx].Tables[I].Schema, '')
          else
            PushItem(Result, Count, Cap, AMaxItems, ackTable,
              FConns[ConnIdx].Tables[I].Name, FConns[ConnIdx].Tables[I].Schema, '');
        end;
      end;

      // Kolom dari tabel yang sudah dimuat ke cache
      for I := 0 to High(FConns[ConnIdx].Tables) do
      begin
        if not FConns[ConnIdx].Tables[I].ColumnsLoaded then
          Continue;
        for J := 0 to High(FConns[ConnIdx].Tables[I].Columns) do
        begin
          if MatchesPrefix(FConns[ConnIdx].Tables[I].Columns[J].Name, PrefixUpper) then
            PushItem(
              Result, Count, Cap, AMaxItems, ackColumn,
              FConns[ConnIdx].Tables[I].Columns[J].Name,
              MakeColDetail(
                FConns[ConnIdx].Tables[I].Columns[J],
                FConns[ConnIdx].Tables[I].Name
              ),
              FConns[ConnIdx].Tables[I].Name
            );
        end;
      end;

      // Skema
      for I := 0 to High(FConns[ConnIdx].Schemas) do
        if MatchesPrefix(FConns[ConnIdx].Schemas[I], PrefixUpper) then
          PushItem(Result, Count, Cap, AMaxItems, ackSchema,
            FConns[ConnIdx].Schemas[I], 'Schema', '');

      // Fungsi
      for I := 0 to High(FConns[ConnIdx].Functions) do
        if MatchesPrefix(FConns[ConnIdx].Functions[I].Name, PrefixUpper) then
          PushItem(Result, Count, Cap, AMaxItems, ackFunction,
            FConns[ConnIdx].Functions[I].Name, FConns[ConnIdx].Functions[I].Schema, '');
    end;

    // Keyword SQL standar
    if AIncludeKeywords then
    begin
      for I := Low(SQL_AUTOCOMPLETE_KEYWORDS) to High(SQL_AUTOCOMPLETE_KEYWORDS) do
        if MatchesPrefix(SQL_AUTOCOMPLETE_KEYWORDS[I], PrefixUpper) then
          PushItem(Result, Count, Cap, AMaxItems, ackKeyword,
            SQL_AUTOCOMPLETE_KEYWORDS[I], 'SQL', '');
    end;

    SetLength(Result, Count);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

finalization
  FreeAndNil(GSchemaCache);

end.
