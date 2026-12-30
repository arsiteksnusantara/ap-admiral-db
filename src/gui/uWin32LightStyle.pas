unit uWin32LightStyle;

{$mode objfpc}{$H+}

interface

uses
  Windows, SysUtils, Types, uDbTypes;

const
  // Konstanta kualitas font Win32 (tidak selalu tersedia di unit Windows FPC)
  CLEARTYPE_QUALITY            = 5;

  // Konstanta pesan & flag kontrol Win32 umum (zero dependency CommCtrl)
  LVM_FIRST                    = $1000;
  LVM_SETBKCOLOR               = LVM_FIRST + 1;
  LVM_SETTEXTCOLOR             = LVM_FIRST + 36;
  LVM_SETTEXTBKCOLOR           = LVM_FIRST + 38;
  LVM_SETEXTENDEDLISTVIEWSTYLE = LVM_FIRST + 54;
  LVS_EX_GRIDLINES             = $00000001;
  LVS_EX_FULLROWSELECT         = $00000020;
  LVS_EX_DOUBLEBUFFER          = $00010000;

  TV_FIRST                     = $1100;
  TVM_SETITEMHEIGHT            = TV_FIRST + 27;
  TVM_SETBKCOLOR               = TV_FIRST + 29;
  TVM_SETTEXTCOLOR             = TV_FIRST + 30;
  TVM_SETEXTENDEDSTYLE         = TV_FIRST + 44;
  TVS_EX_DOUBLEBUFFER          = $00000004;

  DWMWA_USE_IMMERSIVE_DARK_MODE = 20;
  DWMWA_BORDER_COLOR            = 34;

type
  // Palet warna tema terang modern (format Win32 COLORREF = 0x00BBGGRR)
  TLightPalette = record
    WindowBg:       COLORREF; // Latar utama aplikasi
    SurfaceBg:      COLORREF; // Latar panel / editor / grid
    SidebarBg:      COLORREF; // Latar Object Explorer
    ToolbarBg:      COLORREF; // Latar toolbar & statusbar
    HeaderBg:       COLORREF; // Latar header tab / kolom
    HoverBg:        COLORREF; // Latar saat hover
    SelectionBg:    COLORREF; // Latar seleksi aktif
    SelectionBorder:COLORREF; // Garis tepi seleksi
    GridAltRowBg:   COLORREF; // Baris selang-seling Virtual Grid
    GridLine:       COLORREF; // Garis grid halus
    Border:         COLORREF; // Garis pemisah standar
    BorderStrong:   COLORREF; // Garis tepi kontrol fokus/aktif
    Accent:         COLORREF; // Aksen utama (Biru modern)
    AccentDark:     COLORREF; // Aksen tekan/aktif
    TextPrimary:    COLORREF; // Teks utama
    TextSecondary:  COLORREF; // Teks label/sekunder
    TextMuted:      COLORREF; // Teks NULL / placeholder / gutter
    TextOnAccent:   COLORREF; // Teks di atas warna aksen
    EditorGutterBg: COLORREF; // Latar nomor baris SQL editor

    // Warna indikator lingkungan (Dev / Staging / Production)
    EnvDevBg:       COLORREF;
    EnvDevFg:       COLORREF;
    EnvStagingBg:   COLORREF;
    EnvStagingFg:   COLORREF;
    EnvProdBg:      COLORREF;
    EnvProdFg:      COLORREF;
  end;

  // =========================================================================
  // PENGELOLA TEMA TERANG WIN32, CACHE GDI, & DPI SCALING (PURE FPC, WIN64)
  // =========================================================================
  TWin32LightStyle = class
  private
    FDpi: UINT;
    FPalette: TLightPalette;

    // Cache Font GDI
    FFontUi: HFONT;
    FFontUiBold: HFONT;
    FFontUiSmall: HFONT;
    FFontUiTitle: HFONT;
    FFontMono: HFONT;
    FFontMonoBold: HFONT;

    // Cache Brush GDI
    FBrushWindowBg: HBRUSH;
    FBrushSurfaceBg: HBRUSH;
    FBrushSidebarBg: HBRUSH;
    FBrushToolbarBg: HBRUSH;
    FBrushHeaderBg: HBRUSH;
    FBrushHoverBg: HBRUSH;
    FBrushSelectionBg: HBRUSH;
    FBrushGridAltBg: HBRUSH;
    FBrushBorder: HBRUSH;
    FBrushAccent: HBRUSH;
    FBrushEnvDev: HBRUSH;
    FBrushEnvStaging: HBRUSH;
    FBrushEnvProd: HBRUSH;

    // Cache Pen GDI
    FPenBorder: HPEN;
    FPenGridLine: HPEN;
    FPenAccent: HPEN;

    procedure InitPalette;
    procedure CreateFonts;
    procedure CreateBrushesAndPens;
    procedure FreeFonts;
    procedure FreeBrushesAndPens;
    function CreateScaledFont(const AFaceName: UnicodeString;
      APointSize, AWeight: Integer; AQuality: DWORD = CLEARTYPE_QUALITY): HFONT;
  public
    constructor Create;
    destructor Destroy; override;

    // Utilitas warna & DPI
    class function RgbColor(R, G, B: Byte): COLORREF; inline;
    class function GetWindowDpi(AWnd: HWND): UINT;
    procedure UpdateDpi(ANewDpi: UINT);
    function Scale(AValue: Integer): Integer; inline;
    function ScaleForWindow(AWnd: HWND; AValue: Integer): Integer; inline;

    // Warna & brush berbasis lingkungan koneksi
    function GetEnvBgColor(AEnv: TDbEnvType): COLORREF; inline;
    function GetEnvFgColor(AEnv: TDbEnvType): COLORREF; inline;
    function GetEnvBrush(AEnv: TDbEnvType): HBRUSH; inline;

    // Penerapan tema pada jendela & kontrol Win32
    procedure ApplyWindowChrome(AWnd: HWND);
    procedure ApplyExplorerTheme(ACtrl: HWND);
    procedure ApplyFont(AWnd: HWND; AFont: HFONT = 0); inline;
    procedure ApplyFontToChildren(AParent: HWND; AFont: HFONT = 0);
    procedure StyleListView(AListView: HWND; AShowGridLines: Boolean = True);
    procedure StyleTreeView(ATreeView: HWND; AItemHeightPx: Integer = 24);
    procedure StyleEditControl(AEdit: HWND; AMonospace: Boolean = False);

    // Handler pesan WM_CTLCOLOR* siap pakai untuk WindowProc
    function HandleCtlColorStatic(AHdc: HDC; ABackgroundBrush: HBRUSH = 0;
      ATextColor: COLORREF = $FFFFFFFF): LRESULT; inline;
    function HandleCtlColorEdit(AHdc: HDC): LRESULT; inline;

    // Primitif gambar GDI cepat (zero-alloc)
    procedure FillSolidRect(AHdc: HDC; const ARect: TRect; ABrush: HBRUSH); inline;
    procedure FillColorRect(AHdc: HDC; const ARect: TRect; AColor: COLORREF);
    procedure DrawBorderRect(AHdc: HDC; const ARect: TRect; ABrush: HBRUSH = 0); inline;
    procedure DrawHLine(AHdc: HDC; X1, X2, Y: Integer; APen: HPEN = 0); inline;
    procedure DrawVLine(AHdc: HDC; X, Y1, Y2: Integer; APen: HPEN = 0); inline;
    procedure DrawEnvBadge(AHdc: HDC; const ARect: TRect; AEnv: TDbEnvType;
      const ALabel: UnicodeString);
    procedure DrawFlatTab(AHdc: HDC; const ARect: TRect;
      const ATitle: UnicodeString; AActive, AHot: Boolean;
      AStripColor: COLORREF = 0);

    property Dpi: UINT read FDpi;
    property Palette: TLightPalette read FPalette;

    property FontUi: HFONT read FFontUi;
    property FontUiBold: HFONT read FFontUiBold;
    property FontUiSmall: HFONT read FFontUiSmall;
    property FontUiTitle: HFONT read FFontUiTitle;
    property FontMono: HFONT read FFontMono;
    property FontMonoBold: HFONT read FFontMonoBold;

    property BrushWindowBg: HBRUSH read FBrushWindowBg;
    property BrushSurfaceBg: HBRUSH read FBrushSurfaceBg;
    property BrushSidebarBg: HBRUSH read FBrushSidebarBg;
    property BrushToolbarBg: HBRUSH read FBrushToolbarBg;
    property BrushHeaderBg: HBRUSH read FBrushHeaderBg;
    property BrushHoverBg: HBRUSH read FBrushHoverBg;
    property BrushSelectionBg: HBRUSH read FBrushSelectionBg;
    property BrushGridAltBg: HBRUSH read FBrushGridAltBg;
    property BrushBorder: HBRUSH read FBrushBorder;
    property BrushAccent: HBRUSH read FBrushAccent;

    property PenBorder: HPEN read FPenBorder;
    property PenGridLine: HPEN read FPenGridLine;
    property PenAccent: HPEN read FPenAccent;
  end;

// Akses singleton global
function LightStyle: TWin32LightStyle;

implementation

type
  TGetDpiForWindowProc = function(hwnd: HWND): UINT; stdcall;
  TGetDpiForSystemProc = function: UINT; stdcall;
  TSetWindowThemeProc  = function(hwnd: HWND; pszSubAppName, pszSubIdList: PWideChar): HRESULT; stdcall;
  TDwmSetWindowAttributeProc = function(hwnd: HWND; dwAttribute: DWORD;
    pvAttribute: Pointer; cbAttribute: DWORD): HRESULT; stdcall;

var
  GLightStyle: TWin32LightStyle = nil;
  GApisLoaded: Boolean = False;
  GGetDpiForWindow: TGetDpiForWindowProc = nil;
  GGetDpiForSystem: TGetDpiForSystemProc = nil;
  GSetWindowTheme: TSetWindowThemeProc = nil;
  GDwmSetWindowAttribute: TDwmSetWindowAttributeProc = nil;
  GUxThemeMod: HMODULE = 0;
  GDwmApiMod: HMODULE = 0;

procedure EnsureOptionalWinApis;
var
  User32Mod: HMODULE;
begin
  if GApisLoaded then
    Exit;
  GApisLoaded := True;

  User32Mod := GetModuleHandleW('user32.dll');
  if User32Mod <> 0 then
  begin
    Pointer(GGetDpiForWindow) := GetProcAddress(User32Mod, 'GetDpiForWindow');
    Pointer(GGetDpiForSystem) := GetProcAddress(User32Mod, 'GetDpiForSystem');
  end;

  GUxThemeMod := LoadLibraryW('uxtheme.dll');
  if GUxThemeMod <> 0 then
    Pointer(GSetWindowTheme) := GetProcAddress(GUxThemeMod, 'SetWindowTheme');

  GDwmApiMod := LoadLibraryW('dwmapi.dll');
  if GDwmApiMod <> 0 then
    Pointer(GDwmSetWindowAttribute) := GetProcAddress(GDwmApiMod, 'DwmSetWindowAttribute');
end;

function EnumChildSetFontProc(AWnd: HWND; ALParam: LPARAM): BOOL; stdcall;
begin
  SendMessageW(AWnd, WM_SETFONT, WPARAM(ALParam), LPARAM(True));
  Result := True;
end;

function LightStyle: TWin32LightStyle;
begin
  if GLightStyle = nil then
    GLightStyle := TWin32LightStyle.Create;
  Result := GLightStyle;
end;

{ TWin32LightStyle }

class function TWin32LightStyle.RgbColor(R, G, B: Byte): COLORREF; inline;
begin
  Result := COLORREF(R) or (COLORREF(G) shl 8) or (COLORREF(B) shl 16);
end;

class function TWin32LightStyle.GetWindowDpi(AWnd: HWND): UINT;
var
  DC: HDC;
begin
  EnsureOptionalWinApis;
  if (AWnd <> 0) and Assigned(GGetDpiForWindow) then
  begin
    Result := GGetDpiForWindow(AWnd);
    if Result > 0 then
      Exit;
  end;

  if Assigned(GGetDpiForSystem) then
  begin
    Result := GGetDpiForSystem();
    if Result > 0 then
      Exit;
  end;

  DC := GetDC(AWnd);
  if DC <> 0 then
  begin
    Result := UINT(GetDeviceCaps(DC, LOGPIXELSX));
    ReleaseDC(AWnd, DC);
    if Result > 0 then
      Exit;
  end;

  Result := 96;
end;

constructor TWin32LightStyle.Create;
begin
  inherited Create;
  EnsureOptionalWinApis;
  FDpi := GetWindowDpi(0);
  if FDpi < 96 then
    FDpi := 96;

  InitPalette;
  CreateFonts;
  CreateBrushesAndPens;
end;

destructor TWin32LightStyle.Destroy;
begin
  FreeBrushesAndPens;
  FreeFonts;
  inherited Destroy;
end;

procedure TWin32LightStyle.InitPalette;
begin
  FPalette.WindowBg        := RgbColor(245, 246, 248); // #F5F6F8
  FPalette.SurfaceBg       := RgbColor(255, 255, 255); // #FFFFFF
  FPalette.SidebarBg       := RgbColor(243, 245, 248); // #F3F5F8
  FPalette.ToolbarBg       := RgbColor(250, 251, 253); // #FAFBFD
  FPalette.HeaderBg        := RgbColor(238, 241, 246); // #EEF1F6
  FPalette.HoverBg         := RgbColor(232, 238, 247); // #E8EEF7
  FPalette.SelectionBg     := RgbColor(218, 234, 252); // #DAEAFC
  FPalette.SelectionBorder := RgbColor(132, 182, 244); // #84B6F4
  FPalette.GridAltRowBg    := RgbColor(249, 250, 252); // #F9FAFC
  FPalette.GridLine        := RgbColor(229, 233, 240); // #E5E9F0
  FPalette.Border          := RgbColor(212, 218, 227); // #D4DAE3
  FPalette.BorderStrong    := RgbColor(168, 179, 194); // #A8B3C2
  FPalette.Accent          := RgbColor(0, 103, 192);   // #0067C0 (Win11 Blue)
  FPalette.AccentDark      := RgbColor(0, 82, 155);    // #00529B
  FPalette.TextPrimary     := RgbColor(31, 35, 40);    // #1F2328
  FPalette.TextSecondary   := RgbColor(99, 108, 118);  // #636C76
  FPalette.TextMuted       := RgbColor(140, 149, 159); // #8C959F
  FPalette.TextOnAccent    := RgbColor(255, 255, 255); // #FFFFFF
  FPalette.EditorGutterBg  := RgbColor(246, 248, 250); // #F6F8FA

  // Badge / Strip lingkungan koneksi
  FPalette.EnvDevBg        := RgbColor(220, 252, 231); // #DCFCE7
  FPalette.EnvDevFg        := RgbColor(22, 101, 52);   // #166534
  FPalette.EnvStagingBg    := RgbColor(254, 243, 199); // #FEF3C7
  FPalette.EnvStagingFg    := RgbColor(146, 64, 14);   // #92400E
  FPalette.EnvProdBg       := RgbColor(254, 226, 226); // #FEE2E2
  FPalette.EnvProdFg       := RgbColor(185, 28, 28);   // #B91C1C
end;

function TWin32LightStyle.CreateScaledFont(const AFaceName: UnicodeString;
  APointSize, AWeight: Integer; AQuality: DWORD): HFONT;
var
  HeightPx: Integer;
begin
  HeightPx := -MulDiv(APointSize, Integer(FDpi), 72);
  Result := CreateFontW(
    HeightPx, 0, 0, 0,
    AWeight,
    0, 0, 0,
    DEFAULT_CHARSET,
    OUT_DEFAULT_PRECIS,
    CLIP_DEFAULT_PRECIS,
    AQuality,
    DEFAULT_PITCH or FF_DONTCARE,
    PWideChar(AFaceName)
  );
end;

procedure TWin32LightStyle.CreateFonts;
begin
  FreeFonts;
  FFontUi       := CreateScaledFont('Segoe UI', 9, FW_NORMAL);
  FFontUiBold   := CreateScaledFont('Segoe UI', 9, FW_SEMIBOLD);
  FFontUiSmall  := CreateScaledFont('Segoe UI', 8, FW_NORMAL);
  FFontUiTitle  := CreateScaledFont('Segoe UI', 10, FW_SEMIBOLD);
  FFontMono     := CreateScaledFont('Consolas', 10, FW_NORMAL);
  FFontMonoBold := CreateScaledFont('Consolas', 10, FW_BOLD);
end;

procedure TWin32LightStyle.FreeFonts;
  procedure SafeDel(var H: HFONT); inline;
  begin
    if H <> 0 then
    begin
      DeleteObject(H);
      H := 0;
    end;
  end;
begin
  SafeDel(FFontUi);
  SafeDel(FFontUiBold);
  SafeDel(FFontUiSmall);
  SafeDel(FFontUiTitle);
  SafeDel(FFontMono);
  SafeDel(FFontMonoBold);
end;

procedure TWin32LightStyle.CreateBrushesAndPens;
begin
  FreeBrushesAndPens;

  FBrushWindowBg    := CreateSolidBrush(FPalette.WindowBg);
  FBrushSurfaceBg   := CreateSolidBrush(FPalette.SurfaceBg);
  FBrushSidebarBg   := CreateSolidBrush(FPalette.SidebarBg);
  FBrushToolbarBg   := CreateSolidBrush(FPalette.ToolbarBg);
  FBrushHeaderBg    := CreateSolidBrush(FPalette.HeaderBg);
  FBrushHoverBg     := CreateSolidBrush(FPalette.HoverBg);
  FBrushSelectionBg := CreateSolidBrush(FPalette.SelectionBg);
  FBrushGridAltBg   := CreateSolidBrush(FPalette.GridAltRowBg);
  FBrushBorder      := CreateSolidBrush(FPalette.Border);
  FBrushAccent      := CreateSolidBrush(FPalette.Accent);
  FBrushEnvDev      := CreateSolidBrush(FPalette.EnvDevBg);
  FBrushEnvStaging  := CreateSolidBrush(FPalette.EnvStagingBg);
  FBrushEnvProd     := CreateSolidBrush(FPalette.EnvProdBg);

  FPenBorder        := CreatePen(PS_SOLID, 1, FPalette.Border);
  FPenGridLine      := CreatePen(PS_SOLID, 1, FPalette.GridLine);
  FPenAccent        := CreatePen(PS_SOLID, 1, FPalette.Accent);
end;

procedure TWin32LightStyle.FreeBrushesAndPens;
  procedure SafeDelBrush(var H: HBRUSH); inline;
  begin
    if H <> 0 then
    begin
      DeleteObject(H);
      H := 0;
    end;
  end;

  procedure SafeDelPen(var H: HPEN); inline;
  begin
    if H <> 0 then
    begin
      DeleteObject(H);
      H := 0;
    end;
  end;
begin
  SafeDelBrush(FBrushWindowBg);
  SafeDelBrush(FBrushSurfaceBg);
  SafeDelBrush(FBrushSidebarBg);
  SafeDelBrush(FBrushToolbarBg);
  SafeDelBrush(FBrushHeaderBg);
  SafeDelBrush(FBrushHoverBg);
  SafeDelBrush(FBrushSelectionBg);
  SafeDelBrush(FBrushGridAltBg);
  SafeDelBrush(FBrushBorder);
  SafeDelBrush(FBrushAccent);
  SafeDelBrush(FBrushEnvDev);
  SafeDelBrush(FBrushEnvStaging);
  SafeDelBrush(FBrushEnvProd);

  SafeDelPen(FPenBorder);
  SafeDelPen(FPenGridLine);
  SafeDelPen(FPenAccent);
end;

procedure TWin32LightStyle.UpdateDpi(ANewDpi: UINT);
begin
  if (ANewDpi < 72) or (ANewDpi = FDpi) then
    Exit;
  FDpi := ANewDpi;
  CreateFonts;
end;

function TWin32LightStyle.Scale(AValue: Integer): Integer; inline;
begin
  if FDpi = 96 then
    Result := AValue
  else
    Result := MulDiv(AValue, Integer(FDpi), 96);
end;

function TWin32LightStyle.ScaleForWindow(AWnd: HWND; AValue: Integer): Integer; inline;
var
  WinDpi: UINT;
begin
  WinDpi := GetWindowDpi(AWnd);
  if WinDpi = 96 then
    Result := AValue
  else
    Result := MulDiv(AValue, Integer(WinDpi), 96);
end;

function TWin32LightStyle.GetEnvBgColor(AEnv: TDbEnvType): COLORREF; inline;
begin
  case AEnv of
    envStaging:    Result := FPalette.EnvStagingBg;
    envProduction: Result := FPalette.EnvProdBg;
  else
    Result := FPalette.EnvDevBg;
  end;
end;

function TWin32LightStyle.GetEnvFgColor(AEnv: TDbEnvType): COLORREF; inline;
begin
  case AEnv of
    envStaging:    Result := FPalette.EnvStagingFg;
    envProduction: Result := FPalette.EnvProdFg;
  else
    Result := FPalette.EnvDevFg;
  end;
end;

function TWin32LightStyle.GetEnvBrush(AEnv: TDbEnvType): HBRUSH; inline;
begin
  case AEnv of
    envStaging:    Result := FBrushEnvStaging;
    envProduction: Result := FBrushEnvProd;
  else
    Result := FBrushEnvDev;
  end;
end;

procedure TWin32LightStyle.ApplyWindowChrome(AWnd: HWND);
var
  DarkMode: DWORD;
  BorderCol: COLORREF;
begin
  if (AWnd = 0) or (not Assigned(GDwmSetWindowAttribute)) then
    Exit;

  // Pastikan titlebar selalu menggunakan Light Mode konsisten pada Windows 10/11
  DarkMode := 0;
  GDwmSetWindowAttribute(AWnd, DWMWA_USE_IMMERSIVE_DARK_MODE, @DarkMode, SizeOf(DarkMode));

  BorderCol := FPalette.BorderStrong;
  GDwmSetWindowAttribute(AWnd, DWMWA_BORDER_COLOR, @BorderCol, SizeOf(BorderCol));
end;

procedure TWin32LightStyle.ApplyExplorerTheme(ACtrl: HWND);
begin
  if (ACtrl <> 0) and Assigned(GSetWindowTheme) then
    GSetWindowTheme(ACtrl, 'Explorer', nil);
end;

procedure TWin32LightStyle.ApplyFont(AWnd: HWND; AFont: HFONT); inline;
begin
  if AWnd = 0 then
    Exit;
  if AFont = 0 then
    AFont := FFontUi;
  SendMessageW(AWnd, WM_SETFONT, WPARAM(AFont), LPARAM(True));
end;

procedure TWin32LightStyle.ApplyFontToChildren(AParent: HWND; AFont: HFONT);
begin
  if AParent = 0 then
    Exit;
  if AFont = 0 then
    AFont := FFontUi;
  EnumChildWindows(AParent, @EnumChildSetFontProc, LPARAM(AFont));
end;

procedure TWin32LightStyle.StyleListView(AListView: HWND; AShowGridLines: Boolean);
var
  ExStyle: DWORD;
begin
  if AListView = 0 then
    Exit;

  ExStyle := LVS_EX_FULLROWSELECT or LVS_EX_DOUBLEBUFFER;
  if AShowGridLines then
    ExStyle := ExStyle or LVS_EX_GRIDLINES;

  SendMessageW(AListView, LVM_SETEXTENDEDLISTVIEWSTYLE, WPARAM(ExStyle), LPARAM(ExStyle));
  SendMessageW(AListView, LVM_SETBKCOLOR, 0, LPARAM(FPalette.SurfaceBg));
  SendMessageW(AListView, LVM_SETTEXTBKCOLOR, 0, LPARAM(FPalette.SurfaceBg));
  SendMessageW(AListView, LVM_SETTEXTCOLOR, 0, LPARAM(FPalette.TextPrimary));
  ApplyFont(AListView, FFontUi);
  ApplyExplorerTheme(AListView);
end;

procedure TWin32LightStyle.StyleTreeView(ATreeView: HWND; AItemHeightPx: Integer);
begin
  if ATreeView = 0 then
    Exit;

  SendMessageW(ATreeView, TVM_SETEXTENDEDSTYLE, TVS_EX_DOUBLEBUFFER, TVS_EX_DOUBLEBUFFER);
  SendMessageW(ATreeView, TVM_SETBKCOLOR, 0, LPARAM(FPalette.SidebarBg));
  SendMessageW(ATreeView, TVM_SETTEXTCOLOR, 0, LPARAM(FPalette.TextPrimary));
  if AItemHeightPx > 0 then
    SendMessageW(ATreeView, TVM_SETITEMHEIGHT, WPARAM(Scale(AItemHeightPx)), 0);
  ApplyFont(ATreeView, FFontUi);
  ApplyExplorerTheme(ATreeView);
end;

procedure TWin32LightStyle.StyleEditControl(AEdit: HWND; AMonospace: Boolean);
begin
  if AEdit = 0 then
    Exit;
  if AMonospace then
    ApplyFont(AEdit, FFontMono)
  else
    ApplyFont(AEdit, FFontUi);
end;

function TWin32LightStyle.HandleCtlColorStatic(AHdc: HDC;
  ABackgroundBrush: HBRUSH; ATextColor: COLORREF): LRESULT; inline;
begin
  SetBkMode(AHdc, TRANSPARENT);
  if ATextColor = $FFFFFFFF then
    SetTextColor(AHdc, FPalette.TextPrimary)
  else
    SetTextColor(AHdc, ATextColor);

  if ABackgroundBrush <> 0 then
    Result := LRESULT(ABackgroundBrush)
  else
    Result := LRESULT(FBrushWindowBg);
end;

function TWin32LightStyle.HandleCtlColorEdit(AHdc: HDC): LRESULT; inline;
begin
  SetTextColor(AHdc, FPalette.TextPrimary);
  SetBkColor(AHdc, FPalette.SurfaceBg);
  Result := LRESULT(FBrushSurfaceBg);
end;

procedure TWin32LightStyle.FillSolidRect(AHdc: HDC; const ARect: TRect;
  ABrush: HBRUSH); inline;
begin
  if (AHdc <> 0) and (ABrush <> 0) then
    FillRect(AHdc, ARect, ABrush);
end;

procedure TWin32LightStyle.FillColorRect(AHdc: HDC; const ARect: TRect;
  AColor: COLORREF);
var
  PrevBk: COLORREF;
begin
  if AHdc = 0 then
    Exit;
  // ExtTextOutW dengan ETO_OPAQUE menggambar kotak solid tanpa alokasi HBRUSH
  PrevBk := SetBkColor(AHdc, AColor);
  ExtTextOutW(AHdc, 0, 0, ETO_OPAQUE, @ARect, nil, 0, nil);
  SetBkColor(AHdc, PrevBk);
end;

procedure TWin32LightStyle.DrawBorderRect(AHdc: HDC; const ARect: TRect;
  ABrush: HBRUSH); inline;
begin
  if AHdc = 0 then
    Exit;
  if ABrush = 0 then
    ABrush := FBrushBorder;
  FrameRect(AHdc, ARect, ABrush);
end;

procedure TWin32LightStyle.DrawHLine(AHdc: HDC; X1, X2, Y: Integer;
  APen: HPEN); inline;
var
  OldPen: HGDIOBJ;
begin
  if AHdc = 0 then
    Exit;
  if APen = 0 then
    APen := FPenBorder;
  OldPen := SelectObject(AHdc, APen);
  MoveToEx(AHdc, X1, Y, nil);
  LineTo(AHdc, X2, Y);
  SelectObject(AHdc, OldPen);
end;

procedure TWin32LightStyle.DrawVLine(AHdc: HDC; X, Y1, Y2: Integer;
  APen: HPEN); inline;
var
  OldPen: HGDIOBJ;
begin
  if AHdc = 0 then
    Exit;
  if APen = 0 then
    APen := FPenBorder;
  OldPen := SelectObject(AHdc, APen);
  MoveToEx(AHdc, X, Y1, nil);
  LineTo(AHdc, X, Y2);
  SelectObject(AHdc, OldPen);
end;

procedure TWin32LightStyle.DrawEnvBadge(AHdc: HDC; const ARect: TRect;
  AEnv: TDbEnvType; const ALabel: UnicodeString);
var
  OldPen, OldBrush, OldFont: HGDIOBJ;
  TextRc: TRect;
  Radius: Integer;
begin
  if AHdc = 0 then
    Exit;

  Radius := Scale(6);
  OldPen   := SelectObject(AHdc, GetStockObject(NULL_PEN));
  OldBrush := SelectObject(AHdc, GetEnvBrush(AEnv));
  RoundRect(AHdc, ARect.Left, ARect.Top, ARect.Right, ARect.Bottom, Radius, Radius);
  SelectObject(AHdc, OldBrush);
  SelectObject(AHdc, OldPen);

  OldFont := SelectObject(AHdc, FFontUiBold);
  SetBkMode(AHdc, TRANSPARENT);
  SetTextColor(AHdc, GetEnvFgColor(AEnv));
  TextRc := ARect;
  DrawTextW(AHdc, PWideChar(ALabel), Length(ALabel), TextRc,
    DT_CENTER or DT_VCENTER or DT_SINGLELINE or DT_NOPREFIX);
  SelectObject(AHdc, OldFont);
end;

procedure TWin32LightStyle.DrawFlatTab(AHdc: HDC; const ARect: TRect;
  const ATitle: UnicodeString; AActive, AHot: Boolean; AStripColor: COLORREF);
var
  StripRc, TextRc: TRect;
  OldFont: HGDIOBJ;
  StripH: Integer;
begin
  if AHdc = 0 then
    Exit;

  if AActive then
    FillSolidRect(AHdc, ARect, FBrushSurfaceBg)
  else if AHot then
    FillSolidRect(AHdc, ARect, FBrushHoverBg)
  else
    FillSolidRect(AHdc, ARect, FBrushHeaderBg);

  // Garis warna lingkungan/aksen di sisi atas tab aktif
  if AActive then
  begin
    StripH := Scale(3);
    if StripH < 2 then
      StripH := 2;
    StripRc := Rect(ARect.Left, ARect.Top, ARect.Right, ARect.Top + StripH);
    if AStripColor <> 0 then
      FillColorRect(AHdc, StripRc, AStripColor)
    else
      FillSolidRect(AHdc, StripRc, FBrushAccent);
  end
  else
    DrawHLine(AHdc, ARect.Left, ARect.Right, ARect.Bottom - 1, FPenBorder);

  // Garis pemisah kanan tab
  DrawVLine(AHdc, ARect.Right - 1, ARect.Top + Scale(4), ARect.Bottom - Scale(4), FPenBorder);

  // Teks judul tab
  if AActive then
    OldFont := SelectObject(AHdc, FFontUiBold)
  else
    OldFont := SelectObject(AHdc, FFontUi);

  SetBkMode(AHdc, TRANSPARENT);
  if AActive then
    SetTextColor(AHdc, FPalette.TextPrimary)
  else
    SetTextColor(AHdc, FPalette.TextSecondary);

  TextRc := Rect(ARect.Left + Scale(8), ARect.Top, ARect.Right - Scale(8), ARect.Bottom);
  DrawTextW(AHdc, PWideChar(ATitle), Length(ATitle), TextRc,
    DT_LEFT or DT_VCENTER or DT_SINGLELINE or DT_END_ELLIPSIS or DT_NOPREFIX);
  SelectObject(AHdc, OldFont);
end;

finalization
  FreeAndNil(GLightStyle);
  if GDwmApiMod <> 0 then
  begin
    FreeLibrary(GDwmApiMod);
    GDwmApiMod := 0;
  end;
  if GUxThemeMod <> 0 then
  begin
    FreeLibrary(GUxThemeMod);
    GUxThemeMod := 0;
  end;

end.
