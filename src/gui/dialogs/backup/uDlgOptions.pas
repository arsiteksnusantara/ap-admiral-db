unit uDlgOptions;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, Dialogs,
  ComCtrls, StdCtrls, ExtCtrls, Spin,
  uAppConstants, uAppConfig, uAudioManager, uWin32LightStyle;

type
  // =========================================================================
  // DIALOG PENGATURAN APLIKASI (LCL + WIN32 LIGHT STYLE)
  // Mengelola preferensi kueri, keamanan production, audio BASS, & path
  // =========================================================================
  TDlgOptions = class(TForm)
    btnCancel: TButton;
    btnResetDefaults: TButton;
    btnSave: TButton;
    btnTestAudio: TButton;
    bvlQuerySep: TBevel;
    chkAudioEnabled: TCheckBox;
    chkAutoUppercaseSql: TCheckBox;
    chkPlayProdWarning: TCheckBox;
    chkPlayQueryDone: TCheckBox;
    chkPlayQueryError: TCheckBox;
    chkPlayUiClick: TCheckBox;
    chkRequireDbNameOnDrop: TCheckBox;
    chkWarnProdNoWhere: TCheckBox;
    edtAudioDir: TEdit;
    edtEditorFont: TEdit;
    edtSshBinPath: TEdit;
    edtWorkspacePath: TEdit;
    grpAudioEvents: TGroupBox;
    lblAudioDir: TLabel;
    lblEditorFont: TLabel;
    lblHistoryLimit: TLabel;
    lblMaxBufferRows: TLabel;
    lblPageSize: TLabel;
    lblSafetyHint: TLabel;
    lblSshBinPath: TLabel;
    lblTimeoutSec: TLabel;
    lblVolumeCaption: TLabel;
    lblVolumeValue: TLabel;
    lblWorkspacePath: TLabel;
    pcOptions: TPageControl;
    pnlFooter: TPanel;
    pnlSafetyHint: TPanel;
    seEditorFontSize: TSpinEdit;
    seHistoryLimit: TSpinEdit;
    seMaxBufferRows: TSpinEdit;
    sePageSize: TSpinEdit;
    seTimeoutSec: TSpinEdit;
    tbAudioVolume: TTrackBar;
    tsAudio: TTabSheet;
    tsPaths: TTabSheet;
    tsQuery: TTabSheet;
    tsSafety: TTabSheet;
    procedure btnResetDefaultsClick(Sender: TObject);
    procedure btnSaveClick(Sender: TObject);
    procedure btnTestAudioClick(Sender: TObject);
    procedure chkAudioEnabledChange(Sender: TObject);
    procedure FormCreate(Sender: TObject);
    procedure FormShow(Sender: TObject);
    procedure tbAudioVolumeChange(Sender: TObject);
  private
    procedure LoadFromConfig;
    procedure SaveToConfig;
    procedure UpdateAudioControlsState; inline;
    procedure UpdateVolumeLabel; inline;
  public
    class function ExecuteOptions(AOwner: TComponent): Boolean;
  end;

implementation

{$R *.lfm}

{ TDlgOptions }

procedure TDlgOptions.FormCreate(Sender: TObject);
begin
  pcOptions.ActivePage := tsQuery;
  if HandleAllocated then
    LightStyle.ApplyWindowChrome(Handle);
  LoadFromConfig;
end;

procedure TDlgOptions.FormShow(Sender: TObject);
begin
  LightStyle.ApplyWindowChrome(Handle);
end;

procedure TDlgOptions.chkAudioEnabledChange(Sender: TObject);
begin
  UpdateAudioControlsState;
end;

procedure TDlgOptions.tbAudioVolumeChange(Sender: TObject);
begin
  UpdateVolumeLabel;
end;

procedure TDlgOptions.btnTestAudioClick(Sender: TObject);
var
  PrevVol: Integer;
begin
  if not AudioMgr.Initialized then
    AudioMgr.Initialize(Handle);

  if not AudioMgr.Initialized then
    Exit;

  PrevVol := AudioMgr.Volume;
  try
    AudioMgr.SetVolume(tbAudioVolume.Position);
    AudioMgr.Play(aeQueryDone, True);
  finally
    AudioMgr.SetVolume(PrevVol);
  end;
end;

procedure TDlgOptions.btnResetDefaultsClick(Sender: TObject);
begin
  // Kembalikan nilai kontrol ke default (belum tersimpan hingga tombol Simpan ditekan)
  sePageSize.Value               := DEFAULT_PAGE_SIZE;
  seMaxBufferRows.Value          := DEFAULT_MAX_BUFFER_ROWS;
  seTimeoutSec.Value             := DEFAULT_QUERY_TIMEOUT_SEC;
  seHistoryLimit.Value           := 1000;
  edtEditorFont.Text             := 'Consolas';
  seEditorFontSize.Value         := 10;
  chkAutoUppercaseSql.Checked    := True;

  chkWarnProdNoWhere.Checked     := True;
  chkRequireDbNameOnDrop.Checked := True;

  chkAudioEnabled.Checked        := True;
  tbAudioVolume.Position         := DEFAULT_AUDIO_VOLUME;
  chkPlayQueryDone.Checked       := True;
  chkPlayQueryError.Checked      := True;
  chkPlayProdWarning.Checked     := True;
  chkPlayUiClick.Checked         := False;

  edtSshBinPath.Text             := '';

  UpdateVolumeLabel;
  UpdateAudioControlsState;
end;

procedure TDlgOptions.btnSaveClick(Sender: TObject);
begin
  SaveToConfig;
  ModalResult := mrOk;
end;

procedure TDlgOptions.LoadFromConfig;
begin
  // 1. Kueri & Grid
  sePageSize.Value               := AppConfig.Query.DefaultPageSize;
  seMaxBufferRows.Value          := AppConfig.Query.MaxBufferRows;
  seTimeoutSec.Value             := AppConfig.Query.DefaultTimeoutSec;
  seHistoryLimit.Value           := AppConfig.Query.MaxHistoryItems;
  edtEditorFont.Text             := AppConfig.Editor.FontName;
  seEditorFontSize.Value         := AppConfig.Editor.FontSize;
  chkAutoUppercaseSql.Checked    := AppConfig.Editor.AutoUppercaseKeywords;

  // 2. Keamanan Production
  chkWarnProdNoWhere.Checked     := AppConfig.Safety.WarnProductionWithoutWhere;
  chkRequireDbNameOnDrop.Checked := AppConfig.Safety.RequireDbNameOnProdDrop;

  // 3. Audio & Notifikasi
  chkAudioEnabled.Checked        := AppConfig.Audio.Enabled;
  tbAudioVolume.Position         := AppConfig.Audio.Volume;
  chkPlayQueryDone.Checked       := AppConfig.Audio.PlayOnQueryDone;
  chkPlayQueryError.Checked      := AppConfig.Audio.PlayOnQueryError;
  chkPlayProdWarning.Checked     := AppConfig.Audio.PlayOnProdWarning;
  chkPlayUiClick.Checked         := AppConfig.Audio.PlayOnUiClick;

  // 4. Path & Sistem
  edtWorkspacePath.Text          := AppConfig.GetResolvedWorkspaceDbPath;
  edtAudioDir.Text               := AppConfig.GetResolvedAudioDir;
  edtSshBinPath.Text             := AppConfig.Paths.SshBinaryPath;

  UpdateVolumeLabel;
  UpdateAudioControlsState;
end;

procedure TDlgOptions.SaveToConfig;
var
  FontNameClean: string;
begin
  FontNameClean := Trim(edtEditorFont.Text);
  if FontNameClean = '' then
    FontNameClean := 'Consolas';

  // 1. Kueri & Grid
  AppConfig.Query.DefaultPageSize          := sePageSize.Value;
  AppConfig.Query.MaxBufferRows            := seMaxBufferRows.Value;
  AppConfig.Query.DefaultTimeoutSec        := seTimeoutSec.Value;
  AppConfig.Query.MaxHistoryItems          := seHistoryLimit.Value;
  AppConfig.Editor.FontName                := FontNameClean;
  AppConfig.Editor.FontSize                := seEditorFontSize.Value;
  AppConfig.Editor.AutoUppercaseKeywords   := chkAutoUppercaseSql.Checked;

  // 2. Keamanan Production
  AppConfig.Safety.WarnProductionWithoutWhere := chkWarnProdNoWhere.Checked;
  AppConfig.Safety.RequireDbNameOnProdDrop    := chkRequireDbNameOnDrop.Checked;

  // 3. Audio & Notifikasi
  AppConfig.Audio.Enabled                  := chkAudioEnabled.Checked;
  AppConfig.Audio.Volume                   := tbAudioVolume.Position;
  AppConfig.Audio.PlayOnQueryDone          := chkPlayQueryDone.Checked;
  AppConfig.Audio.PlayOnQueryError         := chkPlayQueryError.Checked;
  AppConfig.Audio.PlayOnProdWarning        := chkPlayProdWarning.Checked;
  AppConfig.Audio.PlayOnUiClick            := chkPlayUiClick.Checked;

  // 4. Path & Sistem
  AppConfig.Paths.SshBinaryPath            := Trim(edtSshBinPath.Text);

  AppConfig.Save;
  AudioMgr.ApplyConfig;
end;

procedure TDlgOptions.UpdateAudioControlsState; inline;
var
  IsOn: Boolean;
begin
  IsOn := chkAudioEnabled.Checked;
  lblVolumeCaption.Enabled   := IsOn;
  tbAudioVolume.Enabled      := IsOn;
  lblVolumeValue.Enabled     := IsOn;
  btnTestAudio.Enabled       := IsOn;
  grpAudioEvents.Enabled     := IsOn;
  chkPlayQueryDone.Enabled   := IsOn;
  chkPlayQueryError.Enabled  := IsOn;
  chkPlayProdWarning.Enabled := IsOn;
  chkPlayUiClick.Enabled     := IsOn;
end;

procedure TDlgOptions.UpdateVolumeLabel; inline;
begin
  lblVolumeValue.Caption := IntToStr(tbAudioVolume.Position) + '%';
end;

class function TDlgOptions.ExecuteOptions(AOwner: TComponent): Boolean;
var
  Dlg: TDlgOptions;
begin
  Dlg := TDlgOptions.Create(AOwner);
  try
    Result := (Dlg.ShowModal = mrOk);
  finally
    Dlg.Free;
  end;
end;

end.

