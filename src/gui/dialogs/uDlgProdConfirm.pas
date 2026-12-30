unit uDlgProdConfirm;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, Dialogs, ExtCtrls, StdCtrls,
  uDbTypes, uSafetyGuard, uAudioManager, uWin32LightStyle;

type
  // =========================================================================
  // DIALOG KONFIRMASI KEAMANAN EKSEKUSI PRODUCTION (LCL + WIN32 LIGHT STYLE)
  // Mewajibkan pengetikan nama database target untuk operasi destruktif
  // =========================================================================
  TDlgProdConfirm = class(TForm)
    btnCancel: TButton;
    btnExecute: TButton;
    edtConfirmDb: TEdit;
    lblConfirmPrompt: TLabel;
    lblProfileInfo: TLabel;
    lblReason: TLabel;
    lblSqlCaption: TLabel;
    lblTitle: TLabel;
    memSqlPreview: TMemo;
    pnlBody: TPanel;
    pnlFooter: TPanel;
    pnlHeader: TPanel;
    procedure edtConfirmDbChange(Sender: TObject);
    procedure FormCreate(Sender: TObject);
    procedure FormShow(Sender: TObject);
  private
    FProfile: TConnProfile;
    FCheckResult: TSafetyCheckResult;
    FTargetName: string;
    FRequiresTyping: Boolean;
    procedure ApplyVisualSeverity;
    procedure UpdateExecuteButtonState; inline;
  public
    procedure Configure(const AProfile: TConnProfile; const ASql: string;
      const ACheckResult: TSafetyCheckResult);

    // Helper statis ringkas untuk menampilkan dialog modal dan mengembalikan keputusan
    class function ExecuteConfirm(AOwner: TComponent; const AProfile: TConnProfile;
      const ASql: string; const ACheckResult: TSafetyCheckResult): Boolean;
  end;

implementation

{$R *.lfm}

const
  MAX_SQL_PREVIEW_CHARS = 32768;

{ TDlgProdConfirm }

procedure TDlgProdConfirm.FormCreate(Sender: TObject);
begin
  FRequiresTyping := True;
  FTargetName := '';
  if HandleAllocated then
    LightStyle.ApplyWindowChrome(Handle);
end;

procedure TDlgProdConfirm.FormShow(Sender: TObject);
begin
  LightStyle.ApplyWindowChrome(Handle);
  AudioMgr.PlayProdWarning;

  if FRequiresTyping and edtConfirmDb.Visible and edtConfirmDb.CanFocus then
    edtConfirmDb.SetFocus
  else if btnCancel.CanFocus then
    btnCancel.SetFocus;
end;

procedure TDlgProdConfirm.edtConfirmDbChange(Sender: TObject);
begin
  UpdateExecuteButtonState;
end;

procedure TDlgProdConfirm.ApplyVisualSeverity;
begin
  if FCheckResult.RiskLevel = srDangerDestructive then
  begin
    pnlHeader.Color      := TColor(LightStyle.Palette.EnvProdBg);
    lblTitle.Font.Color  := TColor(LightStyle.Palette.EnvProdFg);
    lblReason.Font.Color := TColor(LightStyle.Palette.EnvProdFg);
    lblTitle.Caption     := 'BAHAYA: Perintah Destruktif pada Koneksi PRODUCTION';
  end
  else
  begin
    pnlHeader.Color      := TColor(LightStyle.Palette.EnvStagingBg);
    lblTitle.Font.Color  := TColor(LightStyle.Palette.EnvStagingFg);
    lblReason.Font.Color := TColor(LightStyle.Palette.EnvStagingFg);
    lblTitle.Caption     := 'PERINGATAN: Operasi Massal pada Koneksi PRODUCTION';
  end;
end;

procedure TDlgProdConfirm.UpdateExecuteButtonState; inline;
begin
  if FRequiresTyping then
    btnExecute.Enabled := TSafetyGuard.VerifyConfirmationInput(FProfile, edtConfirmDb.Text)
  else
    btnExecute.Enabled := True;
end;

procedure TDlgProdConfirm.Configure(const AProfile: TConnProfile;
  const ASql: string; const ACheckResult: TSafetyCheckResult);
var
  PreviewSql, DbLabel: string;
begin
  FProfile        := AProfile;
  FCheckResult    := ACheckResult;
  FTargetName     := TSafetyGuard.GetConfirmationTargetName(AProfile);
  FRequiresTyping := ACheckResult.RequiresDbNameConfirmation and (FTargetName <> '');

  ApplyVisualSeverity;

  if Trim(ACheckResult.Reason) <> '' then
    lblReason.Caption := ACheckResult.Reason
  else
    lblReason.Caption := 'Perintah SQL berisiko tinggi terdeteksi. Pastikan target sudah benar.';

  DbLabel := Trim(AProfile.Database);
  if DbLabel = '' then
    DbLabel := '-';

  lblProfileInfo.Caption := Format('Koneksi: %s (%s) | Database: %s', [
    AProfile.Name, DbEngineToStr(AProfile.Engine), DbLabel
  ]);

  PreviewSql := Trim(ASql);
  if Length(PreviewSql) > MAX_SQL_PREVIEW_CHARS then
    PreviewSql := Copy(PreviewSql, 1, MAX_SQL_PREVIEW_CHARS) + LineEnding + '-- [SQL terpotong untuk pratinjau]';
  memSqlPreview.Text := PreviewSql;

  lblConfirmPrompt.Visible := FRequiresTyping;
  edtConfirmDb.Visible     := FRequiresTyping;
  edtConfirmDb.Text        := '';

  if FRequiresTyping then
  begin
    lblConfirmPrompt.Caption := Format(
      'Ketik "%s" untuk mengaktifkan tombol Eksekusi:', [FTargetName]
    );
    edtConfirmDb.TextHint := FTargetName;
    btnExecute.Default    := True;
  end
  else
    btnExecute.Default    := False;

  UpdateExecuteButtonState;
end;

class function TDlgProdConfirm.ExecuteConfirm(AOwner: TComponent;
  const AProfile: TConnProfile; const ASql: string;
  const ACheckResult: TSafetyCheckResult): Boolean;
var
  Dlg: TDlgProdConfirm;
begin
  if ACheckResult.RiskLevel = srNone then
    Exit(True);

  Dlg := TDlgProdConfirm.Create(AOwner);
  try
    Dlg.Configure(AProfile, ASql, ACheckResult);
    Result := (Dlg.ShowModal = mrOk);
  finally
    Dlg.Free;
  end;
end;

end.

