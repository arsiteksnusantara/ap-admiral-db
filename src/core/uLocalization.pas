unit uLocalization;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, fpjson, jsonparser, Generics.Collections,
  uAppConstants, uAppConfig;

type
  TStringMap = specialize TDictionary<string, string>;

  // =========================================================================
  // PENGELOLA LOKALISASI BILINGUAL (ID / EN) - PURE FPC, O(1) LOOKUP
  // =========================================================================
  TLocalizationManager = class
  private
    FStrings: TStringMap;
    FCurrentLang: string;
    FCurrentLangName: string;
    FConfigDir: string;
    FListeners: array of TNotifyEvent;

    procedure FlattenJsonObject(AObj: TJSONObject; const APrefix: string);
    procedure NotifyListeners;
    function BuildLangFilePath(const ALangCode: string): string; inline;
  public
    constructor Create(const AConfigDir: string = '');
    destructor Destroy; override;

    // Memuat file lang_<code>.json dan meratakan struktur key (dot-notation)
    function LoadLanguage(const ALangCode: string): Boolean;
    function Reload: Boolean;

    // Memindai file lang_*.json yang tersedia di folder config
    function GetAvailableLanguages: TStringArray;

    // Pengambilan teks O(1) dengan fallback aman
    function Get(const AKey: string; const ADefault: string = ''): string;
    function GetFmt(const AKey: string; const AArgs: array of const;
      const ADefault: string = ''): string;

    // Observer ringan agar seluruh Form/Frame dapat memperbarui UI secara langsung
    procedure RegisterListener(AHandler: TNotifyEvent);
    procedure UnregisterListener(AHandler: TNotifyEvent);

    property CurrentLang: string read FCurrentLang;
    property CurrentLangName: string read FCurrentLangName;
  end;

// Akses singleton global & fungsi singkat untuk efisiensi pemanggilan di GUI/Core
function Loc: TLocalizationManager;
function Tr(const AKey: string; const ADefault: string = ''): string; inline;
function TrFmt(const AKey: string; const AArgs: array of const;
  const ADefault: string = ''): string; inline;

implementation

var
  GLocManager: TLocalizationManager = nil;

function Loc: TLocalizationManager;
begin
  if GLocManager = nil then
  begin
    GLocManager := TLocalizationManager.Create(AppConfig.GetResolvedConfigDir);
    if not GLocManager.LoadLanguage(AppConfig.General.Language) then
      GLocManager.LoadLanguage(LANG_DEFAULT);
  end;
  Result := GLocManager;
end;

function Tr(const AKey: string; const ADefault: string): string; inline;
begin
  Result := Loc.Get(AKey, ADefault);
end;

function TrFmt(const AKey: string; const AArgs: array of const;
  const ADefault: string): string; inline;
begin
  Result := Loc.GetFmt(AKey, AArgs, ADefault);
end;

{ TLocalizationManager }

constructor TLocalizationManager.Create(const AConfigDir: string);
begin
  inherited Create;
  FStrings := TStringMap.Create(256);
  FCurrentLang := LANG_DEFAULT;
  FCurrentLangName := 'Bahasa Indonesia';

  if AConfigDir <> '' then
    FConfigDir := IncludeTrailingPathDelimiter(AConfigDir)
  else
    FConfigDir := GetAssetConfigPath('');
end;

destructor TLocalizationManager.Destroy;
begin
  SetLength(FListeners, 0);
  FreeAndNil(FStrings);
  inherited Destroy;
end;

function TLocalizationManager.BuildLangFilePath(const ALangCode: string): string; inline;
begin
  Result := FConfigDir + FILE_LANG_PREFIX + LowerCase(Trim(ALangCode)) + FILE_LANG_EXT;
end;

procedure TLocalizationManager.FlattenJsonObject(AObj: TJSONObject;
  const APrefix: string);
var
  I: Integer;
  Item: TJSONData;
  FullKey: string;
begin
  for I := 0 to AObj.Count - 1 do
  begin
    if APrefix <> '' then
      FullKey := APrefix + '.' + AObj.Names[I]
    else
      FullKey := AObj.Names[I];

    Item := AObj.Items[I];
    case Item.JSONType of
      jtObject:
        FlattenJsonObject(TJSONObject(Item), FullKey);
      jtString, jtNumber, jtBoolean:
        FStrings.AddOrSetValue(FullKey, Item.AsString);
    end;
  end;
end;

procedure TLocalizationManager.NotifyListeners;
var
  I: Integer;
begin
  for I := 0 to High(FListeners) do
  begin
    if Assigned(FListeners[I]) then
      FListeners[I](Self);
  end;
end;

function TLocalizationManager.LoadLanguage(const ALangCode: string): Boolean;
var
  FilePath: string;
  FS: TFileStream;
  RootData: TJSONData;
  Code: string;
begin
  Result := False;
  Code := LowerCase(Trim(ALangCode));
  if Code = '' then
    Code := LANG_DEFAULT;

  FilePath := BuildLangFilePath(Code);
  if not FileExists(FilePath) then
    Exit;

  RootData := nil;
  FS := TFileStream.Create(FilePath, fmOpenRead or fmShareDenyWrite);
  try
    try
      RootData := GetJSON(FS);
      if (RootData <> nil) and (RootData.JSONType = jtObject) then
      begin
        FStrings.Clear;
        FlattenJsonObject(TJSONObject(RootData), '');

        FCurrentLang := Get('meta.code', Code);
        FCurrentLangName := Get('meta.name', UpperCase(Code));
        Result := True;
      end;
    except
      on E: Exception do
        Result := False;
    end;
  finally
    RootData.Free;
    FS.Free;
  end;

  if Result then
    NotifyListeners;
end;

function TLocalizationManager.Reload: Boolean;
begin
  Result := LoadLanguage(FCurrentLang);
end;

function TLocalizationManager.GetAvailableLanguages: TStringArray;
var
  SR: TSearchRec;
  Pattern, NameOnly, Code: string;
  Count, PrefixLen: Integer;
begin
  Result := nil;
  Count := 0;
  PrefixLen := Length(FILE_LANG_PREFIX);
  Pattern := FConfigDir + FILE_LANG_PREFIX + '*' + FILE_LANG_EXT;

  if FindFirst(Pattern, faAnyFile and not faDirectory, SR) = 0 then
  begin
    try
      repeat
        NameOnly := ChangeFileExt(SR.Name, '');
        if Length(NameOnly) > PrefixLen then
        begin
          Code := LowerCase(Copy(NameOnly, PrefixLen + 1, MaxInt));
          SetLength(Result, Count + 1);
          Result[Count] := Code;
          Inc(Count);
        end;
      until FindNext(SR) <> 0;
    finally
      FindClose(SR);
    end;
  end;
end;

function TLocalizationManager.Get(const AKey: string;
  const ADefault: string): string;
begin
  if not FStrings.TryGetValue(AKey, Result) then
  begin
    if ADefault <> '' then
      Result := ADefault
    else
      Result := AKey;
  end;
end;

function TLocalizationManager.GetFmt(const AKey: string;
  const AArgs: array of const; const ADefault: string): string;
var
  FmtStr: string;
begin
  FmtStr := Get(AKey, ADefault);
  try
    Result := Format(FmtStr, AArgs);
  except
    // Cegah crash jika format specifier di file JSON rusak/tidak cocok
    on E: EConvertError do
      Result := FmtStr;
  end;
end;

procedure TLocalizationManager.RegisterListener(AHandler: TNotifyEvent);
var
  I, Len: Integer;
  TargetMethod, CurMethod: TMethod;
begin
  if not Assigned(AHandler) then
    Exit;

  TargetMethod := TMethod(AHandler);
  for I := 0 to High(FListeners) do
  begin
    CurMethod := TMethod(FListeners[I]);
    if (CurMethod.Code = TargetMethod.Code) and (CurMethod.Data = TargetMethod.Data) then
      Exit;
  end;

  Len := Length(FListeners);
  SetLength(FListeners, Len + 1);
  FListeners[Len] := AHandler;
end;

procedure TLocalizationManager.UnregisterListener(AHandler: TNotifyEvent);
var
  I, J, LastIdx: Integer;
  TargetMethod, CurMethod: TMethod;
begin
  if not Assigned(AHandler) then
    Exit;

  TargetMethod := TMethod(AHandler);
  LastIdx := High(FListeners);
  for I := 0 to LastIdx do
  begin
    CurMethod := TMethod(FListeners[I]);
    if (CurMethod.Code = TargetMethod.Code) and (CurMethod.Data = TargetMethod.Data) then
    begin
      for J := I to LastIdx - 1 do
        FListeners[J] := FListeners[J + 1];
      SetLength(FListeners, LastIdx);
      Exit;
    end;
  end;
end;

finalization
  FreeAndNil(GLocManager);

end.

