unit uLibBass;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, DynLibs, Windows, uAppConstants;

const
  // Versi mayor/minor minimum BASS 2.4
  BASSVERSION = $204;

  // Kode error umum BASS
  BASS_OK               = 0;
  BASS_ERROR_MEM        = 1;
  BASS_ERROR_FILEOPEN   = 2;
  BASS_ERROR_DRIVER     = 3;
  BASS_ERROR_HANDLE     = 5;
  BASS_ERROR_FORMAT     = 6;
  BASS_ERROR_INIT       = 8;
  BASS_ERROR_ALREADY    = 14;
  BASS_ERROR_NOCHAN     = 18;
  BASS_ERROR_ILLPARAM   = 20;
  BASS_ERROR_DEVICE     = 23;
  BASS_ERROR_FILEFORM   = 41;
  BASS_ERROR_UNKNOWN    = -1;

  // Flag inisialisasi & pemuatan sample WAV (Unicode Win64)
  BASS_DEVICE_DEFAULT   = 0;
  BASS_SAMPLE_OVER_VOL  = $10000;  // Timpa channel dengan volume terendah
  BASS_SAMPLE_OVER_POS  = $20000;  // Timpa channel yang paling lama berjalan
  BASS_UNICODE          = $80000000;

  // Atribut channel & konfigurasi volume global
  BASS_ATTRIB_VOL           = 2;
  BASS_CONFIG_GVOL_SAMPLE   = 4;   // Rentang 0..10000
  BASS_CONFIG_GVOL_STREAM   = 5;

  // Status aktivitas channel
  BASS_ACTIVE_STOPPED   = 0;
  BASS_ACTIVE_PLAYING   = 1;
  BASS_ACTIVE_STALLED   = 2;
  BASS_ACTIVE_PAUSED    = 3;

type
  HSAMPLE  = DWORD;
  HCHANNEL = DWORD;

  // Deklarasi pointer fungsi C-API bass.dll (Win64 stdcall / Microsoft x64 ABI)
  TBassGetVersion          = function: DWORD; stdcall;
  TBassErrorGetCode        = function: LongInt; stdcall;
  TBassInit                = function(device: LongInt; freq, flags: DWORD;
                               win: HWND; clsid: Pointer): BOOL; stdcall;
  TBassFree                = function: BOOL; stdcall;
  TBassSetConfig           = function(option, value: DWORD): BOOL; stdcall;
  TBassGetConfig           = function(option: DWORD): DWORD; stdcall;
  TBassSampleLoad          = function(mem: BOOL; f: Pointer; offset: QWORD;
                               length, max, flags: DWORD): HSAMPLE; stdcall;
  TBassSampleFree          = function(handle: HSAMPLE): BOOL; stdcall;
  TBassSampleGetChannel    = function(handle: HSAMPLE; flags: DWORD): HCHANNEL; stdcall;
  TBassChannelPlay         = function(handle: DWORD; restart: BOOL): BOOL; stdcall;
  TBassChannelStop         = function(handle: DWORD): BOOL; stdcall;
  TBassChannelSetAttribute = function(handle, attrib: DWORD; value: Single): BOOL; stdcall;
  TBassChannelGetAttribute = function(handle, attrib: DWORD; var value: Single): BOOL; stdcall;
  TBassChannelIsActive     = function(handle: DWORD): DWORD; stdcall;

var
  BASS_GetVersion:          TBassGetVersion = nil;
  BASS_ErrorGetCode:        TBassErrorGetCode = nil;
  BASS_Init:                TBassInit = nil;
  BASS_Free:                TBassFree = nil;
  BASS_SetConfig:           TBassSetConfig = nil;
  BASS_GetConfig:           TBassGetConfig = nil;
  BASS_SampleLoad:          TBassSampleLoad = nil;
  BASS_SampleFree:          TBassSampleFree = nil;
  BASS_SampleGetChannel:    TBassSampleGetChannel = nil;
  BASS_ChannelPlay:         TBassChannelPlay = nil;
  BASS_ChannelStop:         TBassChannelStop = nil;
  BASS_ChannelSetAttribute: TBassChannelSetAttribute = nil;
  BASS_ChannelGetAttribute: TBassChannelGetAttribute = nil;
  BASS_ChannelIsActive:     TBassChannelIsActive = nil;

// Pemuatan dinamis bass.dll agar aplikasi tetap berjalan meski DLL tidak tersedia
function LoadBassLibrary(const ADllPath: string = ''): Boolean;
procedure UnloadBassLibrary;
function IsBassLoaded: Boolean; inline;
function GetBassLastLoadError: string;

implementation

var
  GBassHandle: TLibHandle = NilHandle;
  GBassLoadError: string = '';

procedure ResetProcPointers; inline;
begin
  BASS_GetVersion          := nil;
  BASS_ErrorGetCode        := nil;
  BASS_Init                := nil;
  BASS_Free                := nil;
  BASS_SetConfig           := nil;
  BASS_GetConfig           := nil;
  BASS_SampleLoad          := nil;
  BASS_SampleFree          := nil;
  BASS_SampleGetChannel    := nil;
  BASS_ChannelPlay         := nil;
  BASS_ChannelStop         := nil;
  BASS_ChannelSetAttribute := nil;
  BASS_ChannelGetAttribute := nil;
  BASS_ChannelIsActive     := nil;
end;

function LoadBassLibrary(const ADllPath: string): Boolean;
var
  TargetPath: string;
  Ver: DWORD;

  function BindProc(const AName: PAnsiChar): Pointer;
  begin
    Result := DynLibs.GetProcedureAddress(GBassHandle, AName);
    if Result = nil then
      GBassLoadError := Format('Simbol %s tidak ditemukan pada %s.', [string(AName), TargetPath]);
  end;

begin
  if GBassHandle <> NilHandle then
    Exit(True);

  Result := False;
  GBassLoadError := '';

  if ADllPath <> '' then
    TargetPath := ADllPath
  else
    TargetPath := GetAppBaseDir + DLL_BASS;

  if not FileExists(TargetPath) then
  begin
    GBassLoadError := 'File tidak ditemukan: ' + TargetPath;
    Exit;
  end;

  GBassHandle := DynLibs.LoadLibrary(TargetPath);
  if GBassHandle = NilHandle then
  begin
    GBassLoadError := Format('Gagal memuat %s (WinError %d).', [TargetPath, Windows.GetLastError]);
    Exit;
  end;

  Pointer(BASS_GetVersion)          := BindProc('BASS_GetVersion');
  Pointer(BASS_ErrorGetCode)        := BindProc('BASS_ErrorGetCode');
  Pointer(BASS_Init)                := BindProc('BASS_Init');
  Pointer(BASS_Free)                := BindProc('BASS_Free');
  Pointer(BASS_SetConfig)           := BindProc('BASS_SetConfig');
  Pointer(BASS_GetConfig)           := BindProc('BASS_GetConfig');
  Pointer(BASS_SampleLoad)          := BindProc('BASS_SampleLoad');
  Pointer(BASS_SampleFree)          := BindProc('BASS_SampleFree');
  Pointer(BASS_SampleGetChannel)    := BindProc('BASS_SampleGetChannel');
  Pointer(BASS_ChannelPlay)         := BindProc('BASS_ChannelPlay');
  Pointer(BASS_ChannelStop)         := BindProc('BASS_ChannelStop');
  Pointer(BASS_ChannelSetAttribute) := BindProc('BASS_ChannelSetAttribute');
  Pointer(BASS_ChannelGetAttribute) := BindProc('BASS_ChannelGetAttribute');
  Pointer(BASS_ChannelIsActive)     := BindProc('BASS_ChannelIsActive');

  if GBassLoadError <> '' then
  begin
    UnloadBassLibrary;
    Exit;
  end;

  // Verifikasi kompatibilitas ABI BASS 2.4.x
  Ver := BASS_GetVersion();
  if HiWord(Ver) <> BASSVERSION then
  begin
    GBassLoadError := Format('Versi bass.dll tidak kompatibel (ditemukan 0x%x, diharapkan 2.4).', [Ver]);
    UnloadBassLibrary;
    Exit;
  end;

  Result := True;
end;

procedure UnloadBassLibrary;
begin
  ResetProcPointers;
  if GBassHandle <> NilHandle then
  begin
    DynLibs.FreeLibrary(GBassHandle);
    GBassHandle := NilHandle;
  end;
end;

function IsBassLoaded: Boolean; inline;
begin
  Result := GBassHandle <> NilHandle;
end;

function GetBassLastLoadError: string;
begin
  Result := GBassLoadError;
end;

finalization
  UnloadBassLibrary;

end.
