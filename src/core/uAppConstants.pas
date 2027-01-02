unit uAppConstants;

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

const
  // =========================================================================
  // 1. IDENTITAS APLIKASI & REGISTRASI WINDOWS
  // =========================================================================
  APP_NAME          = 'AdmiralDB';
  APP_VERSION       = '1.0.0-mvp';
  APP_TAGLINE       = 'Lightweight Cross-Engine Database Manager';
  APP_TITLE_FMT     = 'AdmiralDB - [%s - %s]';
  APP_URI_SCHEME    = 'admiraldb';
  APP_CRED_PREFIX   = 'AdmiralDB:';
  APP_MUTEX_NAME    = 'Local\AdmiralDB_Win64_Instance';

  // =========================================================================
  // 2. STRUKTUR DIREKTORI & FILE KONFIGURASI (RELATIF TERHADAP BIN/)
  // =========================================================================
  DIR_ASSET         = 'asset\';
  DIR_DATA          = 'asset\data\';
  DIR_AUDIO         = 'asset\audio\';
  DIR_CONFIG        = 'asset\config\';
  DIR_PLUGINS       = 'plugins\';

  FILE_SETTINGS_INI = 'settings.ini';
  FILE_LAYOUT_INI   = 'layout_win32.ini';
  FILE_WORKSPACE_DB = 'workspace.db';
  FILE_SAMPLE_DB    = 'sample_local.db';
  FILE_LANG_PREFIX  = 'lang_';
  FILE_LANG_EXT     = '.json';

  // =========================================================================
  // 3. NAMA DYNAMIC LINK LIBRARY (WIN64)
  // =========================================================================
  DLL_SQLITE3       = 'sqlite3.dll';
  DLL_MARIADB       = 'libmariadb.dll';
  DLL_LIBPQ         = 'libpq.dll';
  DLL_BASS          = 'bass.dll';

  // =========================================================================
  // 4. ASET AUDIO (WAV)
  // =========================================================================
  AUDIO_QUERY_DONE   = 'query_done.wav';
  AUDIO_QUERY_ERROR  = 'query_error.wav';
  AUDIO_PROD_WARNING = 'prod_warning.wav';
  AUDIO_UI_CLICK     = 'ui_click.wav';

  // =========================================================================
  // 5. KODE BAHASA (BILINGUAL)
  // =========================================================================
  LANG_ID           = 'id';
  LANG_EN           = 'en';
  LANG_DEFAULT      = LANG_ID;

  // =========================================================================
  // 6. PORT DEFAULT DBMS & SSH
  // =========================================================================
  DEFAULT_PORT_MYSQL    = 3306;
  DEFAULT_PORT_MARIADB  = 3306;
  DEFAULT_PORT_POSTGRES = 5432;
  DEFAULT_PORT_SQLITE   = 0;
  DEFAULT_PORT_SSH      = 22;
  DEFAULT_SSH_EXE       = 'C:\Windows\System32\OpenSSH\ssh.exe';

  // =========================================================================
  // 7. BATAS PERFORMA, BUFFER & EKSEKUSI QUERY
  // =========================================================================
  DEFAULT_PAGE_SIZE         = 500;
  DEFAULT_MAX_BUFFER_ROWS   = 5000;
  DEFAULT_QUERY_TIMEOUT_SEC = 60;
  DEFAULT_TAB_STRIP_HEIGHT  = 4;
  DEFAULT_AUDIO_VOLUME      = 70;
  MAX_RECENT_CONNECTIONS    = 10;
  MAX_QUERY_HISTORY_ITEMS   = 500;
  MAX_MULTI_RESULT_TABS     = 16;
  MAX_AUTOCOMPLETE_ITEMS    = 250;
  // =========================================================================
  // 8. PALET WARNA WIN32 LIGHT KONSERVATIF (FORMAT COLORREF: $00BBGGRR)
  // =========================================================================
  CLR_ENV_PROD      = $002F2FD3; // Merah Produksi  (#D32F2F)
  CLR_ENV_STAGING   = $00007CF5; // Oranye Staging  (#F57C00)
  CLR_ENV_DEV       = $003C8E38; // Hijau Dev/Lokal (#388E3C)

  CLR_UI_PANEL_BG   = $00F0F0F0; // Latar panel abu-abu terang Win32 (#F0F0F0)
  CLR_UI_SURFACE    = $00FFFFFF; // Latar editor & grid putih murni  (#FFFFFF)
  CLR_UI_ALT_ROW    = $00FAF9F7; // Warna baris selang-seling grid   (#F7F9FA)
  CLR_UI_BORDER     = $00C0C0C0; // Garis pemisah tipis 1px          (#C0C0C0)
  CLR_UI_TEXT       = $001E1E1E; // Teks utama gelap                 (#1E1E1E)
  CLR_UI_TEXT_MUTED = $00666666; // Teks sekunder / nonaktif         (#666666)
  CLR_UI_SEL_BG     = $00F5E3D0; // Sorotan seleksi halus Win32      (#D0E3F5)

  // Warna Custom Paint untuk Data Grid (NULL & Tipe Data)
  CLR_GRID_NULL     = $00949494; // Abu-abu halus untuk sel (NULL)   (#949494)
  CLR_GRID_NUMBER   = $00A1470D; // Biru tua untuk nilai numerik     (#0D47A1)
  CLR_GRID_BOOL     = $00327D2E; // Hijau gelap untuk nilai boolean  (#2E7D32)
  CLR_GRID_DATE     = $00833B6A; // Ungu halus untuk tanggal/waktu   (#6A3B83)

// Fungsi bantu resolusi path absolut berbasis lokasi executable (bin\)
function GetAppBaseDir: string; inline;
function GetAssetDataPath(const AFileName: string = ''): string; inline;
function GetAssetAudioPath(const AFileName: string = ''): string; inline;
function GetAssetConfigPath(const AFileName: string = ''): string; inline;
function GetPluginDir: string; inline;

implementation

var
  GAppBaseDir: string = '';

function GetAppBaseDir: string; inline;
begin
  if GAppBaseDir = '' then
    GAppBaseDir := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0)));
  Result := GAppBaseDir;
end;

function GetAssetDataPath(const AFileName: string): string; inline;
begin
  Result := GetAppBaseDir + DIR_DATA + AFileName;
end;

function GetAssetAudioPath(const AFileName: string): string; inline;
begin
  Result := GetAppBaseDir + DIR_AUDIO + AFileName;
end;

function GetAssetConfigPath(const AFileName: string): string; inline;
begin
  Result := GetAppBaseDir + DIR_CONFIG + AFileName;
end;

function GetPluginDir: string; inline;
begin
  Result := GetAppBaseDir + DIR_PLUGINS;
end;

end.
