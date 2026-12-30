unit uAudioManager;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Windows, uAppConstants, uAppConfig, uLibBass;

type
  // =========================================================================
  // JENIS EFEK SUARA APLIKASI (SELARAS DENGAN ASET WAV DI BIN/ASSET/AUDIO)
  // =========================================================================
  TAudioEffect = (
    aeQueryDone,
    aeQueryError,
    aeProdWarning,
    aeUiClick
  );

  // =========================================================================
  // PENGELOLA AUDIO EFEK WAV BERBASIS BASS.DLL (WIN64, ZERO-LATENCY PRELOAD)
  // Aman terhadap ketiadaan bass.dll atau perangkat audio (silent fallback)
  // =========================================================================
  TAudioManager = class
  private
    FInitialized: Boolean;
    FAudioDir: string;
    FVolume: Integer; // 0..100
    FSamples: array[TAudioEffect] of HSAMPLE;
    FLock: TRTLCriticalSection;

    function GetEffectFileName(AEffect: TAudioEffect): string; inline;
    function IsEffectEnabledInConfig(AEffect: TAudioEffect): Boolean; inline;
    procedure LoadSample(AEffect: TAudioEffect);
    procedure FreeAllSamples;
    procedure ApplyGlobalVolume;
  public
    constructor Create;
    destructor Destroy; override;

    // Inisialisasi perangkat audio BASS dan preload seluruh sampel WAV ke RAM
    function Initialize(AWindowHandle: HWND = 0): Boolean;
    procedure Shutdown;
    procedure ReloadSamples;

    // Pemutaran O(1) dengan pengecekan konfigurasi AppConfig
    procedure Play(AEffect: TAudioEffect; AForce: Boolean = False);
    procedure PlayQueryDone; inline;
    procedure PlayQueryError; inline;
    procedure PlayProdWarning; inline;
    procedure PlayUiClick; inline;

    // Penyesuaian volume & sinkronisasi dengan AppConfig.Audio
    procedure SetVolume(AVolume: Integer);
    procedure ApplyConfig;

    property Initialized: Boolean read FInitialized;
    property Volume: Integer read FVolume write SetVolume;
  end;

// Akses singleton global
function AudioMgr: TAudioManager;

implementation

var
  GAudioMgr: TAudioManager = nil;

function AudioMgr: TAudioManager;
begin
  if GAudioMgr = nil then
    GAudioMgr := TAudioManager.Create;
  Result := GAudioMgr;
end;

{ TAudioManager }

constructor TAudioManager.Create;
var
  Eff: TAudioEffect;
begin
  inherited Create;
  InitCriticalSection(FLock);
  FInitialized := False;
  FVolume := DEFAULT_AUDIO_VOLUME;
  FAudioDir := '';
  for Eff := Low(TAudioEffect) to High(TAudioEffect) do
    FSamples[Eff] := 0;
end;

destructor TAudioManager.Destroy;
begin
  Shutdown;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

function TAudioManager.GetEffectFileName(AEffect: TAudioEffect): string; inline;
begin
  case AEffect of
    aeQueryDone:   Result := AUDIO_QUERY_DONE;
    aeQueryError:  Result := AUDIO_QUERY_ERROR;
    aeProdWarning: Result := AUDIO_PROD_WARNING;
    aeUiClick:     Result := AUDIO_UI_CLICK;
  else
    Result := '';
  end;
end;

function TAudioManager.IsEffectEnabledInConfig(AEffect: TAudioEffect): Boolean; inline;
begin
  if not AppConfig.Audio.Enabled then
    Exit(False);

  case AEffect of
    aeQueryDone:   Result := AppConfig.Audio.PlayOnQueryDone;
    aeQueryError:  Result := AppConfig.Audio.PlayOnQueryError;
    aeProdWarning: Result := AppConfig.Audio.PlayOnProdWarning;
    aeUiClick:     Result := AppConfig.Audio.PlayOnUiClick;
  else
    Result := False;
  end;
end;

procedure TAudioManager.LoadSample(AEffect: TAudioEffect);
var
  FullPath: string;
  WPath: UnicodeString;
begin
  if FSamples[AEffect] <> 0 then
  begin
    BASS_SampleFree(FSamples[AEffect]);
    FSamples[AEffect] := 0;
  end;

  FullPath := FAudioDir + GetEffectFileName(AEffect);
  if not FileExists(FullPath) then
    Exit;

  // Muat sample WAV ke memori dengan dukungan Unicode path & maksimal 4 kanal simultan
  WPath := UTF8Decode(FullPath);
  FSamples[AEffect] := BASS_SampleLoad(
    False,
    PWideChar(WPath),
    0,
    0,
    4,
    BASS_UNICODE or BASS_SAMPLE_OVER_POS
  );
end;

procedure TAudioManager.FreeAllSamples;
var
  Eff: TAudioEffect;
begin
  for Eff := Low(TAudioEffect) to High(TAudioEffect) do
  begin
    if (FSamples[Eff] <> 0) and IsBassLoaded then
      BASS_SampleFree(FSamples[Eff]);
    FSamples[Eff] := 0;
  end;
end;

procedure TAudioManager.ApplyGlobalVolume;
var
  BassVol: DWORD;
begin
  if not (FInitialized and IsBassLoaded) then
    Exit;

  // Rentang BASS_CONFIG_GVOL_SAMPLE adalah 0..10000
  BassVol := DWORD(FVolume) * 100;
  BASS_SetConfig(BASS_CONFIG_GVOL_SAMPLE, BassVol);
end;

function TAudioManager.Initialize(AWindowHandle: HWND): Boolean;
var
  Eff: TAudioEffect;
begin
  EnterCriticalSection(FLock);
  try
    if FInitialized then
      Exit(True);

    Result := False;
    if not LoadBassLibrary then
      Exit;

    // -1 = perangkat output default Windows, 44.1 kHz standar WAV
    if not BASS_Init(-1, 44100, BASS_DEVICE_DEFAULT, AWindowHandle, nil) then
    begin
      // Jika sudah terinisialisasi sebelumnya, tetap lanjutkan
      if BASS_ErrorGetCode() <> BASS_ERROR_ALREADY then
        Exit;
    end;

    FInitialized := True;
    FAudioDir := AppConfig.GetResolvedAudioDir;
    FVolume := AppConfig.Audio.Volume;
    ApplyGlobalVolume;

    for Eff := Low(TAudioEffect) to High(TAudioEffect) do
      LoadSample(Eff);

    Result := True;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TAudioManager.Shutdown;
begin
  EnterCriticalSection(FLock);
  try
    if not FInitialized then
      Exit;

    FreeAllSamples;
    if IsBassLoaded then
      BASS_Free();
    FInitialized := False;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TAudioManager.ReloadSamples;
var
  Eff: TAudioEffect;
begin
  EnterCriticalSection(FLock);
  try
    if not FInitialized then
      Exit;

    FAudioDir := AppConfig.GetResolvedAudioDir;
    for Eff := Low(TAudioEffect) to High(TAudioEffect) do
      LoadSample(Eff);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TAudioManager.Play(AEffect: TAudioEffect; AForce: Boolean);
var
  SampleHandle: HSAMPLE;
  Chan: HCHANNEL;
  VolFloat: Single;
begin
  if (not AForce) and (not IsEffectEnabledInConfig(AEffect)) then
    Exit;

  if FVolume <= 0 then
    Exit;

  EnterCriticalSection(FLock);
  try
    if not (FInitialized and IsBassLoaded) then
      Exit;

    SampleHandle := FSamples[AEffect];
    if SampleHandle = 0 then
      Exit;

    Chan := BASS_SampleGetChannel(SampleHandle, 0);
    if Chan <> 0 then
    begin
      VolFloat := FVolume / 100.0;
      BASS_ChannelSetAttribute(Chan, BASS_ATTRIB_VOL, VolFloat);
      BASS_ChannelPlay(Chan, True);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TAudioManager.PlayQueryDone; inline;
begin
  Play(aeQueryDone, False);
end;

procedure TAudioManager.PlayQueryError; inline;
begin
  Play(aeQueryError, False);
end;

procedure TAudioManager.PlayProdWarning; inline;
begin
  Play(aeProdWarning, False);
end;

procedure TAudioManager.PlayUiClick; inline;
begin
  Play(aeUiClick, False);
end;

procedure TAudioManager.SetVolume(AVolume: Integer);
begin
  EnterCriticalSection(FLock);
  try
    if AVolume < 0 then
      FVolume := 0
    else if AVolume > 100 then
      FVolume := 100
    else
      FVolume := AVolume;

    ApplyGlobalVolume;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TAudioManager.ApplyConfig;
begin
  SetVolume(AppConfig.Audio.Volume);
  if AppConfig.Audio.Enabled and (not FInitialized) then
    Initialize(0);
end;

finalization
  FreeAndNil(GAudioMgr);

end.
