unit uVisualQueryModel;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils,
  uDbTypes, uDbInterfaces, uDrvFactory;

type
  TVqJoinType = (
    vqjInner,
    vqjLeft,
    vqjRight,
    vqjFull,
    vqjCross
  );

  TVqAggregate = (
    vqaNone,
    vqaGroupBy,
    vqaCount,
    vqaSum,
    vqaAvg,
    vqaMin,
    vqaMax
  );

  TVqSortDir = (
    vqsNone,
    vqsAsc,
    vqsDesc
  );

  TVqLogicalOp = (
    vqlAnd,
    vqlOr
  );

  TVqFilterOp = (
    vqfEq,
    vqfNeq,
    vqfGt,
    vqfGte,
    vqfLt,
    vqfLte,
    vqfLike,
    vqfNotLike,
    vqfIn,
    vqfNotIn,
    vqfIsNull,
    vqfIsNotNull,
    vqfRaw
  );

  TVqTableColumn = record
    Name: string;
    RawType: string;
    IsPrimaryKey: Boolean;
    IsForeignKey: Boolean;
    Selected: Boolean;
  end;
  TVqTableColumnArray = array of TVqTableColumn;

  TVqTableNode = record
    Id: Integer;
    SchemaName: string;
    TableName: string;
    Alias: string;
    Left: Integer;
    Top: Integer;
    Width: Integer;
    Height: Integer;
    Columns: TVqTableColumnArray;
  end;
  TVqTableNodeArray = array of TVqTableNode;
  PVqTableNode = ^TVqTableNode;

  TVqJoinLink = record
    Id: Integer;
    LeftTableId: Integer;
    LeftColumn: string;
    RightTableId: Integer;
    RightColumn: string;
    JoinType: TVqJoinType;
  end;
  TVqJoinLinkArray = array of TVqJoinLink;
  PVqJoinLink = ^TVqJoinLink;

  TVqSelectField = record
    Id: Integer;
    TableId: Integer;       // 0 = ekspresi kustom
    ColumnName: string;     // nama kolom atau ekspresi SQL mentah
    Alias: string;
    Aggregate: TVqAggregate;
    SortDir: TVqSortDir;
    SortOrder: Integer;
    Output: Boolean;
    Criteria: string;       // filter cepat opsional, mis. "= 'PAID'" atau "> 100"
  end;
  TVqSelectFieldArray = array of TVqSelectField;
  PVqSelectField = ^TVqSelectField;

  TVqWhereCondition = record
    Id: Integer;
    TableId: Integer;       // 0 = ekspresi kustom pada ColumnName
    ColumnName: string;
    Op: TVqFilterOp;
    ValueText: string;
    LogicalOp: TVqLogicalOp;
    IsHaving: Boolean;
    Enabled: Boolean;
  end;
  TVqWhereConditionArray = array of TVqWhereCondition;
  PVqWhereCondition = ^TVqWhereCondition;

  // =========================================================================
  // MODEL DATA & GENERATOR SQL UNTUK VISUAL QUERY DESIGNER
  // Menyimpan graf tabel, relasi JOIN, proyeksi kolom, filter, & urutan
  // =========================================================================
  TVisualQueryModel = class
  private
    FTables: TVqTableNodeArray;
    FJoins: TVqJoinLinkArray;
    FFields: TVqSelectFieldArray;
    FConditions: TVqWhereConditionArray;
    FNextId: Integer;
    FDistinct: Boolean;
    FLimitRows: Integer;
    FOffsetRows: Integer;
    FUpdateLock: Integer;
    FDirty: Boolean;
    FOnChange: TNotifyEvent;

    function AllocId: Integer; inline;
    procedure NotifyChange;
    function GenerateUniqueAlias(const ATableName: string): string;
    function GetTableRef(const ADialect: IDbDialect; ATableIdx: Integer): string;
    function BuildColumnExpr(const ADialect: IDbDialect; ATableId: Integer;
      const AColName: string): string;
    function BuildFieldExpr(const ADialect: IDbDialect;
      const AField: TVqSelectField): string;
    function BuildConditionExpr(const ADialect: IDbDialect;
      const ACond: TVqWhereCondition): string;
    function HasAnyAggregate: Boolean;
    function JoinExists(ATableA: Integer; const AColA: string;
      ATableB: Integer; const AColB: string): Boolean;
    procedure AutoLinkForeignKeys(ANewTableId: Integer;
      const ATableDef: TTableDef);
    procedure SetDistinct(AValue: Boolean);
    procedure SetLimitRows(AValue: Integer);
    procedure SetOffsetRows(AValue: Integer);
  public
    constructor Create;
    destructor Destroy; override;

    procedure BeginUpdate; inline;
    procedure EndUpdate; inline;
    procedure Clear;

    // Manajemen Tabel di Kanvas
    function AddTable(const ASchema, ATableName: string;
      const AColumns: TColumnMetaArray; ALeft: Integer = 24;
      ATop: Integer = 24): Integer;
    function AddTableFromDef(const ATableDef: TTableDef;
      ALeft: Integer = 24; ATop: Integer = 24;
      AAutoDetectJoins: Boolean = True): Integer;
    procedure RemoveTable(ATableId: Integer);
    function FindTableIndex(ATableId: Integer): Integer;
    function GetTablePtr(ATableId: Integer): PVqTableNode;
    procedure MoveTable(ATableId, ALeft, ATop: Integer);
    procedure ResizeTable(ATableId, AWidth, AHeight: Integer);
    procedure SetTableAlias(ATableId: Integer; const AAlias: string);
    procedure SetColumnSelected(ATableId: Integer; const AColName: string;
      ASelected: Boolean);
    procedure SelectAllColumns(ATableId: Integer; ASelected: Boolean);

    // Manajemen Relasi JOIN
    function AddJoin(ALeftTableId: Integer; const ALeftCol: string;
      ARightTableId: Integer; const ARightCol: string;
      AJoinType: TVqJoinType = vqjInner): Integer;
    function FindJoinIndex(AJoinId: Integer): Integer;
    procedure UpdateJoinType(AJoinId: Integer; AJoinType: TVqJoinType);
    procedure RemoveJoin(AJoinId: Integer);

    // Manajemen Field Proyeksi (SELECT / GROUP BY / ORDER BY)
    function AddSelectField(ATableId: Integer; const AColName: string;
      const AAlias: string = ''; AAggregate: TVqAggregate = vqaNone;
      ASortDir: TVqSortDir = vqsNone; AOutput: Boolean = True): Integer;
    function FindFieldIndex(AFieldId: Integer): Integer;
    function FindFieldByTableCol(ATableId: Integer; const AColName: string): Integer;
    procedure UpdateSelectField(AFieldId: Integer; const AAlias: string;
      AAggregate: TVqAggregate; ASortDir: TVqSortDir; ASortOrder: Integer;
      AOutput: Boolean; const ACriteria: string);
    procedure RemoveSelectField(AFieldId: Integer);
    procedure MoveSelectField(AFromIdx, AToIdx: Integer);

    // Manajemen Kondisi WHERE / HAVING
    function AddCondition(ATableId: Integer; const AColName: string;
      AOp: TVqFilterOp; const AValueText: string;
      ALogicalOp: TVqLogicalOp = vqlAnd; AIsHaving: Boolean = False): Integer;
    function FindConditionIndex(ACondId: Integer): Integer;
    procedure UpdateCondition(ACondId: Integer; AOp: TVqFilterOp;
      const AValueText: string; ALogicalOp: TVqLogicalOp;
      AIsHaving, AEnabled: Boolean);
    procedure RemoveCondition(ACondId: Integer);

    // Generator SQL Lintas-Engine (SQLite / MySQL / MariaDB / PostgreSQL)
    function GenerateSQL(AEngine: TDbEngineType): string;

    // Utilitas Konversi Enum
    class function JoinTypeToSql(AJoinType: TVqJoinType): string;
    class function AggregateToStr(AAgg: TVqAggregate): string;
    class function FilterOpToSql(AOp: TVqFilterOp): string;

    property Tables: TVqTableNodeArray read FTables;
    property Joins: TVqJoinLinkArray read FJoins;
    property Fields: TVqSelectFieldArray read FFields;
    property Conditions: TVqWhereConditionArray read FConditions;
    property Distinct: Boolean read FDistinct write SetDistinct;
    property LimitRows: Integer read FLimitRows write SetLimitRows;
    property OffsetRows: Integer read FOffsetRows write SetOffsetRows;
    property OnChange: TNotifyEvent read FOnChange write FOnChange;
  end;

implementation

const
  DEFAULT_NODE_WIDTH   = 196;
  DEFAULT_NODE_HEIGHT  = 210;
  DEFAULT_ROW_HEIGHT   = 20;
  NODE_HEADER_HEIGHT   = 28;
  MIN_NODE_HEIGHT      = 88;
  MAX_AUTO_NODE_HEIGHT = 280;

{ TVisualQueryModel }

constructor TVisualQueryModel.Create;
begin
  inherited Create;
  FNextId := 1;
  FDistinct := False;
  FLimitRows := 0;
  FOffsetRows := 0;
  FUpdateLock := 0;
  FDirty := False;
end;

destructor TVisualQueryModel.Destroy;
begin
  Clear;
  inherited Destroy;
end;

function TVisualQueryModel.AllocId: Integer; inline;
begin
  Result := FNextId;
  Inc(FNextId);
end;

procedure TVisualQueryModel.BeginUpdate; inline;
begin
  Inc(FUpdateLock);
end;

procedure TVisualQueryModel.EndUpdate; inline;
begin
  if FUpdateLock > 0 then
    Dec(FUpdateLock);
  if (FUpdateLock = 0) and FDirty then
  begin
    FDirty := False;
    if Assigned(FOnChange) then
      FOnChange(Self);
  end;
end;

procedure TVisualQueryModel.NotifyChange;
begin
  if FUpdateLock > 0 then
  begin
    FDirty := True;
    Exit;
  end;
  if Assigned(FOnChange) then
    FOnChange(Self);
end;

procedure TVisualQueryModel.Clear;
begin
  FTables := nil;
  FJoins := nil;
  FFields := nil;
  FConditions := nil;
  FNextId := 1;
  FDistinct := False;
  FLimitRows := 0;
  FOffsetRows := 0;
  NotifyChange;
end;

procedure TVisualQueryModel.SetDistinct(AValue: Boolean);
begin
  if FDistinct = AValue then
    Exit;
  FDistinct := AValue;
  NotifyChange;
end;

procedure TVisualQueryModel.SetLimitRows(AValue: Integer);
begin
  if AValue < 0 then
    AValue := 0;
  if FLimitRows = AValue then
    Exit;
  FLimitRows := AValue;
  NotifyChange;
end;

procedure TVisualQueryModel.SetOffsetRows(AValue: Integer);
begin
  if AValue < 0 then
    AValue := 0;
  if FOffsetRows = AValue then
    Exit;
  FOffsetRows := AValue;
  NotifyChange;
end;

function TVisualQueryModel.GenerateUniqueAlias(const ATableName: string): string;
var
  BaseName, Candidate: string;
  Suffix, I: Integer;
  Exists: Boolean;
begin
  BaseName := Trim(ATableName);
  if BaseName = '' then
    BaseName := 't';

  // Jika nama tabel belum dipakai di kanvas, biarkan alias kosong (pakai nama asli)
  Exists := False;
  for I := 0 to High(FTables) do
    if SameText(FTables[I].TableName, BaseName) or SameText(FTables[I].Alias, BaseName) then
    begin
      Exists := True;
      Break;
    end;

  if not Exists then
    Exit('');

  Suffix := 1;
  repeat
    Candidate := BaseName + '_' + IntToStr(Suffix);
    Exists := False;
    for I := 0 to High(FTables) do
      if SameText(FTables[I].TableName, Candidate) or SameText(FTables[I].Alias, Candidate) then
      begin
        Exists := True;
        Break;
      end;
    Inc(Suffix);
  until not Exists;

  Result := Candidate;
end;

function TVisualQueryModel.AddTable(const ASchema, ATableName: string;
  const AColumns: TColumnMetaArray; ALeft, ATop: Integer): Integer;
var
  Idx, I, CalcH: Integer;
begin
  Result := AllocId;
  Idx := Length(FTables);
  SetLength(FTables, Idx + 1);

  FTables[Idx].Id         := Result;
  FTables[Idx].SchemaName := Trim(ASchema);
  FTables[Idx].TableName  := Trim(ATableName);
  FTables[Idx].Alias      := GenerateUniqueAlias(ATableName);
  FTables[Idx].Left       := ALeft;
  FTables[Idx].Top        := ATop;
  FTables[Idx].Width      := DEFAULT_NODE_WIDTH;

  SetLength(FTables[Idx].Columns, Length(AColumns));
  for I := 0 to High(AColumns) do
  begin
    FTables[Idx].Columns[I].Name         := AColumns[I].Name;
    FTables[Idx].Columns[I].RawType      := AColumns[I].RawTypeName;
    FTables[Idx].Columns[I].IsPrimaryKey := AColumns[I].IsPrimaryKey;
    FTables[Idx].Columns[I].IsForeignKey := False;
    FTables[Idx].Columns[I].Selected     := False;
  end;

  CalcH := NODE_HEADER_HEIGHT + (Length(AColumns) * DEFAULT_ROW_HEIGHT) + 10;
  if CalcH < MIN_NODE_HEIGHT then
    CalcH := MIN_NODE_HEIGHT
  else if CalcH > MAX_AUTO_NODE_HEIGHT then
    CalcH := MAX_AUTO_NODE_HEIGHT;
  FTables[Idx].Height := CalcH;

  NotifyChange;
end;

function TVisualQueryModel.JoinExists(ATableA: Integer; const AColA: string;
  ATableB: Integer; const AColB: string): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(FJoins) do
  begin
    if ((FJoins[I].LeftTableId = ATableA) and SameText(FJoins[I].LeftColumn, AColA) and
        (FJoins[I].RightTableId = ATableB) and SameText(FJoins[I].RightColumn, AColB)) or
       ((FJoins[I].LeftTableId = ATableB) and SameText(FJoins[I].LeftColumn, AColB) and
        (FJoins[I].RightTableId = ATableA) and SameText(FJoins[I].RightColumn, AColA)) then
      Exit(True);
  end;
  Result := False;
end;

procedure TVisualQueryModel.AutoLinkForeignKeys(ANewTableId: Integer;
  const ATableDef: TTableDef);
var
  NewIdx, F, C, T: Integer;
  FkCol, RefCol: string;
begin
  NewIdx := FindTableIndex(ANewTableId);
  if NewIdx < 0 then
    Exit;

  // Tandai kolom FK pada tabel baru dan hubungkan otomatis bila tabel referensi sudah ada
  for F := 0 to High(ATableDef.ForeignKeys) do
  begin
    if (Length(ATableDef.ForeignKeys[F].Columns) = 0) or
       (Length(ATableDef.ForeignKeys[F].RefColumns) = 0) then
      Continue;

    FkCol  := ATableDef.ForeignKeys[F].Columns[0];
    RefCol := ATableDef.ForeignKeys[F].RefColumns[0];

    for C := 0 to High(FTables[NewIdx].Columns) do
      if SameText(FTables[NewIdx].Columns[C].Name, FkCol) then
      begin
        FTables[NewIdx].Columns[C].IsForeignKey := True;
        Break;
      end;

    for T := 0 to High(FTables) do
    begin
      if FTables[T].Id = ANewTableId then
        Continue;
      if SameText(FTables[T].TableName, ATableDef.ForeignKeys[F].RefTable) then
      begin
        if not JoinExists(FTables[T].Id, RefCol, ANewTableId, FkCol) then
          AddJoin(FTables[T].Id, RefCol, ANewTableId, FkCol, vqjInner);
        Break;
      end;
    end;
  end;
end;

function TVisualQueryModel.AddTableFromDef(const ATableDef: TTableDef;
  ALeft, ATop: Integer; AAutoDetectJoins: Boolean): Integer;
begin
  BeginUpdate;
  try
    Result := AddTable(
      ATableDef.Meta.Schema,
      ATableDef.Meta.Name,
      ATableDef.Columns,
      ALeft,
      ATop
    );
    if AAutoDetectJoins and (Length(ATableDef.ForeignKeys) > 0) then
      AutoLinkForeignKeys(Result, ATableDef);
  finally
    EndUpdate;
  end;
end;

procedure TVisualQueryModel.RemoveTable(ATableId: Integer);
var
  Idx, I, W: Integer;
begin
  Idx := FindTableIndex(ATableId);
  if Idx < 0 then
    Exit;

  BeginUpdate;
  try
    // Hapus tabel
    for I := Idx to High(FTables) - 1 do
      FTables[I] := FTables[I + 1];
    SetLength(FTables, Length(FTables) - 1);

    // Hapus JOIN yang terkait
    W := 0;
    for I := 0 to High(FJoins) do
    begin
      if (FJoins[I].LeftTableId <> ATableId) and (FJoins[I].RightTableId <> ATableId) then
      begin
        if W <> I then
          FJoins[W] := FJoins[I];
        Inc(W);
      end;
    end;
    SetLength(FJoins, W);

    // Hapus field proyeksi yang terkait
    W := 0;
    for I := 0 to High(FFields) do
    begin
      if FFields[I].TableId <> ATableId then
      begin
        if W <> I then
          FFields[W] := FFields[I];
        Inc(W);
      end;
    end;
    SetLength(FFields, W);

    // Hapus kondisi WHERE/HAVING yang terkait
    W := 0;
    for I := 0 to High(FConditions) do
    begin
      if FConditions[I].TableId <> ATableId then
      begin
        if W <> I then
          FConditions[W] := FConditions[I];
        Inc(W);
      end;
    end;
    SetLength(FConditions, W);

    NotifyChange;
  finally
    EndUpdate;
  end;
end;

function TVisualQueryModel.FindTableIndex(ATableId: Integer): Integer;
var
  I: Integer;
begin
  for I := 0 to High(FTables) do
    if FTables[I].Id = ATableId then
      Exit(I);
  Result := -1;
end;

function TVisualQueryModel.GetTablePtr(ATableId: Integer): PVqTableNode;
var
  Idx: Integer;
begin
  Idx := FindTableIndex(ATableId);
  if Idx >= 0 then
    Result := @FTables[Idx]
  else
    Result := nil;
end;

procedure TVisualQueryModel.MoveTable(ATableId, ALeft, ATop: Integer);
var
  Idx: Integer;
begin
  Idx := FindTableIndex(ATableId);
  if Idx < 0 then
    Exit;

  if ALeft < 0 then ALeft := 0;
  if ATop < 0 then ATop := 0;

  FTables[Idx].Left := ALeft;
  FTables[Idx].Top  := ATop;
end;

procedure TVisualQueryModel.ResizeTable(ATableId, AWidth, AHeight: Integer);
var
  Idx: Integer;
begin
  Idx := FindTableIndex(ATableId);
  if Idx < 0 then
    Exit;

  if AWidth < 120 then AWidth := 120;
  if AHeight < MIN_NODE_HEIGHT then AHeight := MIN_NODE_HEIGHT;

  FTables[Idx].Width  := AWidth;
  FTables[Idx].Height := AHeight;
end;

procedure TVisualQueryModel.SetTableAlias(ATableId: Integer; const AAlias: string);
var
  Idx: Integer;
  Clean: string;
begin
  Idx := FindTableIndex(ATableId);
  if Idx < 0 then
    Exit;

  Clean := Trim(AAlias);
  if FTables[Idx].Alias = Clean then
    Exit;

  FTables[Idx].Alias := Clean;
  NotifyChange;
end;

procedure TVisualQueryModel.SetColumnSelected(ATableId: Integer;
  const AColName: string; ASelected: Boolean);
var
  TIdx, C, FIdx: Integer;
begin
  TIdx := FindTableIndex(ATableId);
  if TIdx < 0 then
    Exit;

  BeginUpdate;
  try
    for C := 0 to High(FTables[TIdx].Columns) do
      if SameText(FTables[TIdx].Columns[C].Name, AColName) then
      begin
        FTables[TIdx].Columns[C].Selected := ASelected;
        Break;
      end;

    FIdx := FindFieldByTableCol(ATableId, AColName);
    if ASelected then
    begin
      if FIdx < 0 then
        AddSelectField(ATableId, AColName);
    end
    else
    begin
      if FIdx >= 0 then
        RemoveSelectField(FFields[FIdx].Id);
    end;
  finally
    EndUpdate;
  end;
end;

procedure TVisualQueryModel.SelectAllColumns(ATableId: Integer; ASelected: Boolean);
var
  TIdx, C: Integer;
begin
  TIdx := FindTableIndex(ATableId);
  if TIdx < 0 then
    Exit;

  BeginUpdate;
  try
    for C := 0 to High(FTables[TIdx].Columns) do
      SetColumnSelected(ATableId, FTables[TIdx].Columns[C].Name, ASelected);
  finally
    EndUpdate;
  end;
end;

function TVisualQueryModel.AddJoin(ALeftTableId: Integer; const ALeftCol: string;
  ARightTableId: Integer; const ARightCol: string; AJoinType: TVqJoinType): Integer;
var
  Idx: Integer;
begin
  if (ALeftTableId = ARightTableId) or
     (FindTableIndex(ALeftTableId) < 0) or
     (FindTableIndex(ARightTableId) < 0) then
    Exit(-1);

  if (AJoinType <> vqjCross) and
     JoinExists(ALeftTableId, ALeftCol, ARightTableId, ARightCol) then
    Exit(-1);

  Result := AllocId;
  Idx := Length(FJoins);
  SetLength(FJoins, Idx + 1);

  FJoins[Idx].Id           := Result;
  FJoins[Idx].LeftTableId  := ALeftTableId;
  FJoins[Idx].LeftColumn   := Trim(ALeftCol);
  FJoins[Idx].RightTableId := ARightTableId;
  FJoins[Idx].RightColumn  := Trim(ARightCol);
  FJoins[Idx].JoinType     := AJoinType;

  NotifyChange;
end;

function TVisualQueryModel.FindJoinIndex(AJoinId: Integer): Integer;
var
  I: Integer;
begin
  for I := 0 to High(FJoins) do
    if FJoins[I].Id = AJoinId then
      Exit(I);
  Result := -1;
end;

procedure TVisualQueryModel.UpdateJoinType(AJoinId: Integer; AJoinType: TVqJoinType);
var
  Idx: Integer;
begin
  Idx := FindJoinIndex(AJoinId);
  if Idx < 0 then
    Exit;
  if FJoins[Idx].JoinType = AJoinType then
    Exit;
  FJoins[Idx].JoinType := AJoinType;
  NotifyChange;
end;

procedure TVisualQueryModel.RemoveJoin(AJoinId: Integer);
var
  Idx, I: Integer;
begin
  Idx := FindJoinIndex(AJoinId);
  if Idx < 0 then
    Exit;

  for I := Idx to High(FJoins) - 1 do
    FJoins[I] := FJoins[I + 1];
  SetLength(FJoins, Length(FJoins) - 1);
  NotifyChange;
end;

function TVisualQueryModel.AddSelectField(ATableId: Integer; const AColName,
  AAlias: string; AAggregate: TVqAggregate; ASortDir: TVqSortDir;
  AOutput: Boolean): Integer;
var
  Idx: Integer;
begin
  Result := AllocId;
  Idx := Length(FFields);
  SetLength(FFields, Idx + 1);

  FFields[Idx].Id         := Result;
  FFields[Idx].TableId    := ATableId;
  FFields[Idx].ColumnName := Trim(AColName);
  FFields[Idx].Alias      := Trim(AAlias);
  FFields[Idx].Aggregate  := AAggregate;
  FFields[Idx].SortDir    := ASortDir;
  FFields[Idx].SortOrder  := 0;
  FFields[Idx].Output     := AOutput;
  FFields[Idx].Criteria   := '';

  NotifyChange;
end;

function TVisualQueryModel.FindFieldIndex(AFieldId: Integer): Integer;
var
  I: Integer;
begin
  for I := 0 to High(FFields) do
    if FFields[I].Id = AFieldId then
      Exit(I);
  Result := -1;
end;

function TVisualQueryModel.FindFieldByTableCol(ATableId: Integer;
  const AColName: string): Integer;
var
  I: Integer;
begin
  for I := 0 to High(FFields) do
    if (FFields[I].TableId = ATableId) and SameText(FFields[I].ColumnName, AColName) then
      Exit(I);
  Result := -1;
end;

procedure TVisualQueryModel.UpdateSelectField(AFieldId: Integer;
  const AAlias: string; AAggregate: TVqAggregate; ASortDir: TVqSortDir;
  ASortOrder: Integer; AOutput: Boolean; const ACriteria: string);
var
  Idx: Integer;
begin
  Idx := FindFieldIndex(AFieldId);
  if Idx < 0 then
    Exit;

  FFields[Idx].Alias     := Trim(AAlias);
  FFields[Idx].Aggregate := AAggregate;
  FFields[Idx].SortDir   := ASortDir;
  FFields[Idx].SortOrder := ASortOrder;
  FFields[Idx].Output    := AOutput;
  FFields[Idx].Criteria  := Trim(ACriteria);
  NotifyChange;
end;

procedure TVisualQueryModel.RemoveSelectField(AFieldId: Integer);
var
  Idx, I, TIdx, C: Integer;
  TableId: Integer;
  ColName: string;
begin
  Idx := FindFieldIndex(AFieldId);
  if Idx < 0 then
    Exit;

  TableId := FFields[Idx].TableId;
  ColName := FFields[Idx].ColumnName;

  for I := Idx to High(FFields) - 1 do
    FFields[I] := FFields[I + 1];
  SetLength(FFields, Length(FFields) - 1);

  // Sinkronkan status checkbox di node tabel jika tidak ada field duplikat lain
  if (TableId > 0) and (FindFieldByTableCol(TableId, ColName) < 0) then
  begin
    TIdx := FindTableIndex(TableId);
    if TIdx >= 0 then
      for C := 0 to High(FTables[TIdx].Columns) do
        if SameText(FTables[TIdx].Columns[C].Name, ColName) then
        begin
          FTables[TIdx].Columns[C].Selected := False;
          Break;
        end;
  end;

  NotifyChange;
end;

procedure TVisualQueryModel.MoveSelectField(AFromIdx, AToIdx: Integer);
var
  Temp: TVqSelectField;
  I: Integer;
begin
  if (AFromIdx < 0) or (AFromIdx > High(FFields)) or
     (AToIdx < 0) or (AToIdx > High(FFields)) or
     (AFromIdx = AToIdx) then
    Exit;

  Temp := FFields[AFromIdx];
  if AFromIdx < AToIdx then
    for I := AFromIdx to AToIdx - 1 do
      FFields[I] := FFields[I + 1]
  else
    for I := AFromIdx downto AToIdx + 1 do
      FFields[I] := FFields[I - 1];
  FFields[AToIdx] := Temp;
  NotifyChange;
end;

function TVisualQueryModel.AddCondition(ATableId: Integer;
  const AColName: string; AOp: TVqFilterOp; const AValueText: string;
  ALogicalOp: TVqLogicalOp; AIsHaving: Boolean): Integer;
var
  Idx: Integer;
begin
  Result := AllocId;
  Idx := Length(FConditions);
  SetLength(FConditions, Idx + 1);

  FConditions[Idx].Id         := Result;
  FConditions[Idx].TableId    := ATableId;
  FConditions[Idx].ColumnName := Trim(AColName);
  FConditions[Idx].Op         := AOp;
  FConditions[Idx].ValueText  := Trim(AValueText);
  FConditions[Idx].LogicalOp  := ALogicalOp;
  FConditions[Idx].IsHaving   := AIsHaving;
  FConditions[Idx].Enabled    := True;

  NotifyChange;
end;

function TVisualQueryModel.FindConditionIndex(ACondId: Integer): Integer;
var
  I: Integer;
begin
  for I := 0 to High(FConditions) do
    if FConditions[I].Id = ACondId then
      Exit(I);
  Result := -1;
end;

procedure TVisualQueryModel.UpdateCondition(ACondId: Integer; AOp: TVqFilterOp;
  const AValueText: string; ALogicalOp: TVqLogicalOp;
  AIsHaving, AEnabled: Boolean);
var
  Idx: Integer;
begin
  Idx := FindConditionIndex(ACondId);
  if Idx < 0 then
    Exit;

  FConditions[Idx].Op        := AOp;
  FConditions[Idx].ValueText := Trim(AValueText);
  FConditions[Idx].LogicalOp := ALogicalOp;
  FConditions[Idx].IsHaving  := AIsHaving;
  FConditions[Idx].Enabled   := AEnabled;
  NotifyChange;
end;

procedure TVisualQueryModel.RemoveCondition(ACondId: Integer);
var
  Idx, I: Integer;
begin
  Idx := FindConditionIndex(ACondId);
  if Idx < 0 then
    Exit;

  for I := Idx to High(FConditions) - 1 do
    FConditions[I] := FConditions[I + 1];
  SetLength(FConditions, Length(FConditions) - 1);
  NotifyChange;
end;

function TVisualQueryModel.GetTableRef(const ADialect: IDbDialect;
  ATableIdx: Integer): string;
begin
  if (ATableIdx < 0) or (ATableIdx > High(FTables)) then
    Exit('');

  if FTables[ATableIdx].Alias <> '' then
    Result := ADialect.QuoteIdent(FTables[ATableIdx].Alias)
  else
    Result := ADialect.QuoteIdent(FTables[ATableIdx].TableName);
end;

function TVisualQueryModel.BuildColumnExpr(const ADialect: IDbDialect;
  ATableId: Integer; const AColName: string): string;
var
  TIdx: Integer;
begin
  if ATableId <= 0 then
    Exit(Trim(AColName));

  TIdx := FindTableIndex(ATableId);
  if TIdx < 0 then
    Exit(ADialect.QuoteIdent(AColName));

  if AColName = '*' then
    Result := GetTableRef(ADialect, TIdx) + '.*'
  else
    Result := GetTableRef(ADialect, TIdx) + '.' + ADialect.QuoteIdent(AColName);
end;

function TVisualQueryModel.BuildFieldExpr(const ADialect: IDbDialect;
  const AField: TVqSelectField): string;
var
  BaseExpr: string;
begin
  BaseExpr := BuildColumnExpr(ADialect, AField.TableId, AField.ColumnName);
  case AField.Aggregate of
    vqaCount: Result := 'COUNT(' + BaseExpr + ')';
    vqaSum:   Result := 'SUM(' + BaseExpr + ')';
    vqaAvg:   Result := 'AVG(' + BaseExpr + ')';
    vqaMin:   Result := 'MIN(' + BaseExpr + ')';
    vqaMax:   Result := 'MAX(' + BaseExpr + ')';
  else
    Result := BaseExpr;
  end;
end;

function TVisualQueryModel.BuildConditionExpr(const ADialect: IDbDialect;
  const ACond: TVqWhereCondition): string;
var
  Lhs, Val: string;
begin
  Lhs := BuildColumnExpr(ADialect, ACond.TableId, ACond.ColumnName);
  Val := Trim(ACond.ValueText);

  case ACond.Op of
    vqfIsNull:    Result := Lhs + ' IS NULL';
    vqfIsNotNull: Result := Lhs + ' IS NOT NULL';
    vqfRaw:
      if Lhs <> '' then
        Result := Lhs + ' ' + Val
      else
        Result := Val;
    vqfIn, vqfNotIn:
      begin
        if (Val <> '') and (Val[1] <> '(') then
          Val := '(' + Val + ')';
        Result := Lhs + ' ' + FilterOpToSql(ACond.Op) + ' ' + Val;
      end;
  else
    Result := Lhs + ' ' + FilterOpToSql(ACond.Op) + ' ' + Val;
  end;
end;

function TVisualQueryModel.HasAnyAggregate: Boolean;
var
  I: Integer;
begin
  for I := 0 to High(FFields) do
    if FFields[I].Aggregate <> vqaNone then
      Exit(True);
  Result := False;
end;

function TVisualQueryModel.GenerateSQL(AEngine: TDbEngineType): string;
var
  Dialect: IDbDialect;
  SB: TStringBuilder;
  TableCount, I, J, K, CurIdx, NextIdx, PlacedCount: Integer;
  Placed: array of Boolean;
  JoinUsed: array of Boolean;
  OrderIdx: array of Integer;
  FoundNext, HasAgg, FirstItem, IsAggField: Boolean;
  Expr, TableSql, JoinSql, CriteriaStr: string;

  function FormatTableDecl(AIdx: Integer): string;
  begin
    if FTables[AIdx].SchemaName <> '' then
      Result := Dialect.QuoteIdent(FTables[AIdx].SchemaName) + '.' +
        Dialect.QuoteIdent(FTables[AIdx].TableName)
    else
      Result := Dialect.QuoteIdent(FTables[AIdx].TableName);

    if FTables[AIdx].Alias <> '' then
      Result := Result + ' AS ' + Dialect.QuoteIdent(FTables[AIdx].Alias);
  end;

  function FlipJoinForReverse(AType: TVqJoinType): TVqJoinType;
  begin
    case AType of
      vqjLeft:  Result := vqjRight;
      vqjRight: Result := vqjLeft;
    else
      Result := AType;
    end;
  end;

  function FormatSortKey(const AField: TVqSelectField): string;
  begin
    if AField.Alias <> '' then
      Result := Dialect.QuoteIdent(AField.Alias)
    else
      Result := BuildFieldExpr(Dialect, AField);
  end;

begin
  TableCount := Length(FTables);
  if TableCount = 0 then
    Exit('');

  Dialect := TDbDriverFactory.GetDialect(AEngine);
  SB := TStringBuilder.Create(512);
  try
    // 1. SELECT
    if FDistinct then
      SB.Append('SELECT DISTINCT')
    else
      SB.Append('SELECT');

    FirstItem := True;
    for I := 0 to High(FFields) do
    begin
      if not FFields[I].Output then
        Continue;
      if not FirstItem then
        SB.Append(',');
      FirstItem := False;

      Expr := BuildFieldExpr(Dialect, FFields[I]);
      SB.Append(LineEnding).Append('  ').Append(Expr);
      if FFields[I].Alias <> '' then
        SB.Append(' AS ').Append(Dialect.QuoteIdent(FFields[I].Alias));
    end;

    if FirstItem then
    begin
      if TableCount = 1 then
        SB.Append(LineEnding).Append('  *')
      else
        SB.Append(LineEnding).Append('  ').Append(GetTableRef(Dialect, 0)).Append('.*');
    end;

    // 2. FROM + JOIN (urutkan tabel berdasarkan graf relasi agar referensi selalu valid)
    SetLength(Placed, TableCount);
    SetLength(JoinUsed, Length(FJoins));
    for I := 0 to TableCount - 1 do
      Placed[I] := False;
    for I := 0 to High(FJoins) do
      JoinUsed[I] := False;

    SB.Append(LineEnding).Append('FROM ').Append(FormatTableDecl(0));
    Placed[0] := True;
    PlacedCount := 1;

    while PlacedCount < TableCount do
    begin
      FoundNext := False;

      // Cari tabel berikutnya yang terhubung lewat JOIN ke tabel yang sudah ditempatkan
      for J := 0 to High(FJoins) do
      begin
        if JoinUsed[J] then
          Continue;

        CurIdx  := FindTableIndex(FJoins[J].LeftTableId);
        NextIdx := FindTableIndex(FJoins[J].RightTableId);
        if (CurIdx < 0) or (NextIdx < 0) then
          Continue;

        if Placed[CurIdx] and (not Placed[NextIdx]) then
        begin
          JoinSql := JoinTypeToSql(FJoins[J].JoinType);
          TableSql := FormatTableDecl(NextIdx);
          SB.Append(LineEnding).Append(JoinSql).Append(' ').Append(TableSql);
          if FJoins[J].JoinType <> vqjCross then
          begin
            SB.Append(' ON ')
              .Append(BuildColumnExpr(Dialect, FJoins[J].LeftTableId, FJoins[J].LeftColumn))
              .Append(' = ')
              .Append(BuildColumnExpr(Dialect, FJoins[J].RightTableId, FJoins[J].RightColumn));
          end;

          Placed[NextIdx] := True;
          JoinUsed[J] := True;
          Inc(PlacedCount);
          FoundNext := True;

          // Gabungkan semua JOIN tambahan antara tabel yang baru ditempatkan dan tabel lama
          for K := J + 1 to High(FJoins) do
          begin
            if JoinUsed[K] or (FJoins[K].JoinType = vqjCross) then
              Continue;
            if ((FJoins[K].LeftTableId = FTables[NextIdx].Id) and
                (FindTableIndex(FJoins[K].RightTableId) >= 0) and
                Placed[FindTableIndex(FJoins[K].RightTableId)]) or
               ((FJoins[K].RightTableId = FTables[NextIdx].Id) and
                (FindTableIndex(FJoins[K].LeftTableId) >= 0) and
                Placed[FindTableIndex(FJoins[K].LeftTableId)]) then
            begin
              SB.Append(' AND ')
                .Append(BuildColumnExpr(Dialect, FJoins[K].LeftTableId, FJoins[K].LeftColumn))
                .Append(' = ')
                .Append(BuildColumnExpr(Dialect, FJoins[K].RightTableId, FJoins[K].RightColumn));
              JoinUsed[K] := True;
            end;
          end;

          Break;
        end
        else if Placed[NextIdx] and (not Placed[CurIdx]) then
        begin
          JoinSql := JoinTypeToSql(FlipJoinForReverse(FJoins[J].JoinType));
          TableSql := FormatTableDecl(CurIdx);
          SB.Append(LineEnding).Append(JoinSql).Append(' ').Append(TableSql);
          if FJoins[J].JoinType <> vqjCross then
          begin
            SB.Append(' ON ')
              .Append(BuildColumnExpr(Dialect, FJoins[J].RightTableId, FJoins[J].RightColumn))
              .Append(' = ')
              .Append(BuildColumnExpr(Dialect, FJoins[J].LeftTableId, FJoins[J].LeftColumn));
          end;

          Placed[CurIdx] := True;
          JoinUsed[J] := True;
          Inc(PlacedCount);
          FoundNext := True;
          Break;
        end;
      end;

      // Tabel terpisah tanpa JOIN -> CROSS JOIN agar tetap valid secara sintaks
      if not FoundNext then
      begin
        for I := 0 to TableCount - 1 do
          if not Placed[I] then
          begin
            SB.Append(LineEnding).Append('CROSS JOIN ').Append(FormatTableDecl(I));
            Placed[I] := True;
            Inc(PlacedCount);
            Break;
          end;
      end;
    end;

    // 3. WHERE (dari FConditions + inline Criteria pada field non-agregat)
    FirstItem := True;
    for I := 0 to High(FConditions) do
    begin
      if (not FConditions[I].Enabled) or FConditions[I].IsHaving then
        Continue;
      Expr := BuildConditionExpr(Dialect, FConditions[I]);
      if Trim(Expr) = '' then
        Continue;

      if FirstItem then
      begin
        SB.Append(LineEnding).Append('WHERE ').Append(Expr);
        FirstItem := False;
      end
      else
      begin
        if FConditions[I].LogicalOp = vqlOr then
          SB.Append(LineEnding).Append('  OR ').Append(Expr)
        else
          SB.Append(LineEnding).Append('  AND ').Append(Expr);
      end;
    end;

    for I := 0 to High(FFields) do
    begin
      CriteriaStr := Trim(FFields[I].Criteria);
      IsAggField := FFields[I].Aggregate in [vqaCount, vqaSum, vqaAvg, vqaMin, vqaMax];
      if (CriteriaStr = '') or IsAggField then
        Continue;

      Expr := BuildColumnExpr(Dialect, FFields[I].TableId, FFields[I].ColumnName) + ' ' + CriteriaStr;
      if FirstItem then
      begin
        SB.Append(LineEnding).Append('WHERE ').Append(Expr);
        FirstItem := False;
      end
      else
        SB.Append(LineEnding).Append('  AND ').Append(Expr);
    end;

    // 4. GROUP BY (otomatis untuk kolom non-agregat bila ada fungsi agregat)
    HasAgg := HasAnyAggregate;
    if HasAgg then
    begin
      FirstItem := True;
      for I := 0 to High(FFields) do
      begin
        IsAggField := FFields[I].Aggregate in [vqaCount, vqaSum, vqaAvg, vqaMin, vqaMax];
        if IsAggField then
          Continue;
        if (FFields[I].Aggregate = vqaGroupBy) or FFields[I].Output then
        begin
          Expr := BuildColumnExpr(Dialect, FFields[I].TableId, FFields[I].ColumnName);
          if FirstItem then
          begin
            SB.Append(LineEnding).Append('GROUP BY ').Append(Expr);
            FirstItem := False;
          end
          else
            SB.Append(', ').Append(Expr);
        end;
      end;
    end;

    // 5. HAVING (dari FConditions IsHaving + inline Criteria pada field agregat)
    FirstItem := True;
    for I := 0 to High(FConditions) do
    begin
      if (not FConditions[I].Enabled) or (not FConditions[I].IsHaving) then
        Continue;
      Expr := BuildConditionExpr(Dialect, FConditions[I]);
      if Trim(Expr) = '' then
        Continue;

      if FirstItem then
      begin
        SB.Append(LineEnding).Append('HAVING ').Append(Expr);
        FirstItem := False;
      end
      else
      begin
        if FConditions[I].LogicalOp = vqlOr then
          SB.Append(LineEnding).Append('  OR ').Append(Expr)
        else
          SB.Append(LineEnding).Append('  AND ').Append(Expr);
      end;
    end;

    for I := 0 to High(FFields) do
    begin
      CriteriaStr := Trim(FFields[I].Criteria);
      IsAggField := FFields[I].Aggregate in [vqaCount, vqaSum, vqaAvg, vqaMin, vqaMax];
      if (CriteriaStr = '') or (not IsAggField) then
        Continue;

      Expr := BuildFieldExpr(Dialect, FFields[I]) + ' ' + CriteriaStr;
      if FirstItem then
      begin
        SB.Append(LineEnding).Append('HAVING ').Append(Expr);
        FirstItem := False;
      end
      else
        SB.Append(LineEnding).Append('  AND ').Append(Expr);
    end;

    // 6. ORDER BY (diurutkan berdasarkan SortOrder, lalu indeks field)
    SetLength(OrderIdx, 0);
    for I := 0 to High(FFields) do
      if FFields[I].SortDir <> vqsNone then
      begin
        K := Length(OrderIdx);
        SetLength(OrderIdx, K + 1);
        OrderIdx[K] := I;
      end;

    // Insertion sort sederhana (jumlah kolom ORDER BY umumnya sangat kecil)
    for I := 1 to High(OrderIdx) do
    begin
      CurIdx := OrderIdx[I];
      J := I - 1;
      while (J >= 0) and (FFields[OrderIdx[J]].SortOrder > FFields[CurIdx].SortOrder) do
      begin
        OrderIdx[J + 1] := OrderIdx[J];
        Dec(J);
      end;
      OrderIdx[J + 1] := CurIdx;
    end;

    for I := 0 to High(OrderIdx) do
    begin
      CurIdx := OrderIdx[I];
      if I = 0 then
        SB.Append(LineEnding).Append('ORDER BY ')
      else
        SB.Append(', ');

      SB.Append(FormatSortKey(FFields[CurIdx]));
      if FFields[CurIdx].SortDir = vqsDesc then
        SB.Append(' DESC')
      else
        SB.Append(' ASC');
    end;

    // 7. LIMIT / OFFSET
    if FLimitRows > 0 then
    begin
      SB.Append(LineEnding).Append('LIMIT ').Append(IntToStr(FLimitRows));
      if FOffsetRows > 0 then
        SB.Append(' OFFSET ').Append(IntToStr(FOffsetRows));
    end;

    SB.Append(';');
    Result := SB.ToString;
  finally
    SB.Free;
  end;
end;

class function TVisualQueryModel.JoinTypeToSql(AJoinType: TVqJoinType): string;
begin
  case AJoinType of
    vqjInner: Result := 'INNER JOIN';
    vqjLeft:  Result := 'LEFT JOIN';
    vqjRight: Result := 'RIGHT JOIN';
    vqjFull:  Result := 'FULL OUTER JOIN';
    vqjCross: Result := 'CROSS JOIN';
  else
    Result := 'INNER JOIN';
  end;
end;

class function TVisualQueryModel.AggregateToStr(AAgg: TVqAggregate): string;
begin
  case AAgg of
    vqaNone:    Result := '';
    vqaGroupBy: Result := 'GROUP BY';
    vqaCount:   Result := 'COUNT';
    vqaSum:     Result := 'SUM';
    vqaAvg:     Result := 'AVG';
    vqaMin:     Result := 'MIN';
    vqaMax:     Result := 'MAX';
  else
    Result := '';
  end;
end;

class function TVisualQueryModel.FilterOpToSql(AOp: TVqFilterOp): string;
begin
  case AOp of
    vqfEq:        Result := '=';
    vqfNeq:       Result := '<>';
    vqfGt:        Result := '>';
    vqfGte:       Result := '>=';
    vqfLt:        Result := '<';
    vqfLte:       Result := '<=';
    vqfLike:      Result := 'LIKE';
    vqfNotLike:   Result := 'NOT LIKE';
    vqfIn:        Result := 'IN';
    vqfNotIn:     Result := 'NOT IN';
    vqfIsNull:    Result := 'IS NULL';
    vqfIsNotNull: Result := 'IS NOT NULL';
    vqfRaw:       Result := '';
  else
    Result := '=';
  end;
end;

end.
