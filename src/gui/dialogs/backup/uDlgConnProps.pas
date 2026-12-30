unit uDlgConnProps;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, Dialogs,
  ComCtrls, StdCtrls, ExtCtrls, Spin,
  uAppConstants, uAppConfig, uDbTypes, uWinCredVault,
  uDrvFactory, uAudioManager, uWin32LightStyle;

type
  // =========================================================================
  // DIALOG PROPERTI KONEKSI DATABASE (LCL + WIN32 LIGHT STYLE)
  // Mengelola profil koneksi, SSH tunnel, SSL, uji koneksi, & Credential Vault
  // =========================================================================
  TDlgConnProps = class(TForm)
    btnBrowseFile: TButton;
    btnBrowseSshKey: TButton;
    btnCancel: TButton;
    btnSave: TButton;
    btnTabColor: TColorButton;
    btnTestConn: TButton;
    bvlAdvSep: TBevel;
    chkSavePassword: TCheckBox;
    chkSshEnabled: TCheckBox;
    chkSshUsePass: TCheckBox;
    chkUseSsl: TCheckBox;
    cmbEngine: TComboBox;
    cmbEnvType: TComboBox;
    cmbSslMode: TComboBox;
    dlgColor: TColorDialog;
    dlgOpenFile: TOpenDialog;
    edtConnName: TEdit;
    edtDatabase: TEdit;
    edtHost: TEdit;
    edtPassword: TEdit;
    edtSchema: TEdit;
    edtSshHost: TEdit;
    edtSshKeyPath: TEdit;
    edtSshPass: TEdit;
    edtSshUser: TEdit;
    edtUsername: TEdit;
    lblConnName: TLabel;
    lblDatabase: TLabel;
    lblEngine: TLabel;
    lblEnvType: TLabel;
    lblHost: TLabel;
    lblNotes: TLabel;
    lblPassword: TLabel;
    lblPort: TLabel;
    lblSchema: TLabel;
    lblSshHost: TLabel;
    lblSshKeyPath: TLabel;
    lblSshLocalPort: TLabel;
    lblSshLocalPortHint: TLabel;
    lblSshPass: TLabel;
    lblSshPort: TLabel;
    lblSshUser: TLabel;
    lblSslMode: TLabel;
    lblTabColor: TLabel;
    lblTestStatus: TLabel;
    lblTimeout: TLabel;
    lblUsername: TLabel;
    memNotes: TMemo;
    pcConnProps: TPageControl;
    pnlFooter: TPanel;
    sePort: TSpinEdit;
    seSshLocalPort: TSpinEdit;
    seSshPort: TSpinEdit;
    seTimeoutSec: TSpinEdit;
    tsGeneral: TTabSheet;
    tsSsh: TTabSheet;
    tsSslAdvanced: TTabSheet;
    procedure btnBrowseFileClick(Sender: TObject);
    procedure btnBrowseSshKeyClick(Sender: TObject);
    procedure btnSaveClick(Sender: TObject);
    procedure btnTestConnClick(Sender: TObject);
    procedure chkSshEnabledChange(Sender: TObject);
    procedure chkSshUsePassChange(Sender: TObject);
    procedure chkUseSslChange(Sender: TObject);
    procedure cmbEngineChange(Sender: TObject);
    procedure cmbEnvTypeChange(Sender: TObject);
    procedure FormCreate(Sender: TObject);
    procedure FormShow(Sender: TObject);
  private
    FProfile: TConnProfile;
    FUserPickedColor: Boolean;
    FLoading: Boolean;

    function GetSelectedEngine: TDbEngineType; inline;
    function GetSelectedEnv: TDbEnvType; inline;
    class function DefaultPortForEngine(AEngine: TDbEngineType): Word; inline;
    procedure UpdateEngineControls(AAdjustDefaultPort: Boolean);
    procedure UpdateSshControls; inline;
    procedure UpdateSslControls; inline;
    function ValidateInputs(out AErrMsg: string): Boolean;
    function BuildProfileFromUi: TConnProfile;
    procedure LoadFromProfile(const AProfile: TConnProfile);
  public
    property Profile: TConnProfile read FProfile;

    // Menyimpan atau menghapus kredensial di Windows Credential Manager sesuai pilihan user
    procedure PersistCredentials(const AConnId: string);

    // Helper statis untuk membuat atau mengedit profil koneksi secara modal
    class function ExecuteEdit(AOwner: TComponent; var AProfile: TConnProfile;
      out ASavePasswordToVault: Boolean; out ASshPassword: string): Boolean;
  end;

implementation

{$R *.lfm}

{ TDlgConnProps }

procedure TDlgConnProps.FormCreate(Sender: TObject);
begin
  FLoading := False;
  FUserPickedColor := False;
  pcConnProps.ActivePage := tsGeneral;
  lblTestStatus.Caption := '';
  if HandleAllocated then
    LightStyle.ApplyWindowChrome(Handle);
end;

procedure TDlgConnProps.FormShow(Sender: TObject);
begin
  LightStyle.ApplyWindowChrome(Handle);
  if edtConnName.CanFocus then
    edtConnName.SetFocus;
end;

function TDlgConnProps.GetSelectedEngine: TDbEngineType; inline;
begin
  case cmbEngine.ItemIndex of
    0: Result := deSQLite;
    1: Result := deMySQL;
    2: Result := deMariaDB;
    3: Result := dePostgreSQL;
  else
    Result := deSQLite;
  end;
end;

function TDlgConnProps.GetSelectedEnv: TDbEnvType; inline;
begin
  case cmbEnvType.ItemIndex of
    1: Result := envStaging;
    2: Result := envProduction;
  else
    Result := envDev;
  end;
end;

class function TDlgConnProps.DefaultPortForEngine(AEngine: TDbEngineType): Word; inline;
begin
  case AEngine of
    deSQLite:     Result := 0;
    deMySQL,
    deMariaDB:    Result := DEFAULT_PORT_MARIADB;
    dePostgreSQL: Result := DEFAULT_PORT_POSTGRES;
  else
    Result := 0;
  end;
end;

procedure TDlgConnProps.UpdateEngineControls(AAdjustDefaultPort: Boolean);
var
  Eng: TDbEngineType;
  IsSqlite, IsPg: Boolean;
  CurPort: Integer;
begin
  Eng := GetSelectedEngine;
  IsSqlite := (Eng = deSQLite);
  IsPg := (Eng = dePostgreSQL);

  if IsSqlite then
  begin
    lblHost.Caption := 'File Database:';
    edtHost.TextHint := 'asset\data\sample_local.db atau :memory:';
  end
  else
  begin
    lblHost.Caption := 'Host / IP:';
    edtHost.TextHint := '127.0.0.1';
  end;

  btnBrowseFile.Visible   := IsSqlite;
  lblPort.Enabled         := not IsSqlite;
  sePort.Enabled          := not IsSqlite;
  lblUsername.Enabled     := not IsSqlite;
  edtUsername.Enabled     := not IsSqlite;
  lblPassword.Enabled     := not IsSqlite;
  edtPassword.Enabled     := not IsSqlite;
  chkSavePassword.Enabled := not IsSqlite;

  lblSchema.Enabled       := IsPg;
  edtSchema.Enabled       := IsPg;

  tsSsh.TabVisible        := not IsSqlite;
  chkUseSsl.Enabled       := not IsSqlite;

  if AAdjustDefaultPort then
  begin
    CurPort := sePort.Value;
    if IsSqlite then
      sePort.Value := 0
    else if (CurPort = 0) or (CurPort = DEFAULT_PORT_MARIADB) or (CurPort = DEFAULT_PORT_POSTGRES) then
      sePort.Value := DefaultPortForEngine(Eng);

    if IsPg and (Trim(edtSchema.Text) = '') then
      edtSchema.Text := 'public';
  end;

  UpdateSshControls;
  UpdateSslControls;
end;

procedure TDlgConnProps.UpdateSshControls; inline;
var
  SshOn, PassOn: Boolean;
begin
  SshOn := (GetSelectedEngine <> deSQLite) and chkSshEnabled.Checked;
  PassOn := SshOn and chkSshUsePass.Checked;

  lblSshHost.Enabled          := SshOn;
  edtSshHost.Enabled          := SshOn;
  lblSshPort.Enabled          := SshOn;
  seSshPort.Enabled           := SshOn;
  lblSshUser.Enabled          := SshOn;
  edtSshUser.Enabled          := SshOn;
  lblSshKeyPath.Enabled       := SshOn;
  edtSshKeyPath.Enabled       := SshOn;
  btnBrowseSshKey.Enabled     := SshOn;
  lblSshLocalPort.Enabled     := SshOn;
  seSshLocalPort.Enabled      := SshOn;
  lblSshLocalPortHint.Enabled := SshOn;
  chkSshUsePass.Enabled       := SshOn;
  lblSshPass.Enabled          := PassOn;
  edtSshPass.Enabled          := PassOn;
end;

procedure TDlgConnProps.UpdateSslControls; inline;
var
  SslOn: Boolean;
begin
  SslOn := (GetSelectedEngine <> deSQLite) and chkUseSsl.Checked;
  lblSslMode.Enabled := SslOn;
  cmbSslMode.Enabled := SslOn;
end;

procedure TDlgConnProps.cmbEngineChange(Sender: TObject);
begin
  if not FLoading then
    UpdateEngineControls(True);
end;

procedure TDlgConnProps.cmbEnvTypeChange(Sender: TObject);
begin
  if (not FLoading) and (not FUserPickedColor) then
    btnTabColor.ButtonColor := TColor(GetDefaultColorForEnv(GetSelectedEnv));
end;

procedure TDlgConnProps.chkSshEnabledChange(Sender: TObject);
begin
  UpdateSshControls;
end;

procedure TDlgConnProps.chkSshUsePassChange(Sender: TObject);
begin
  UpdateSshControls;
end;

procedure TDlgConnProps.chkUseSslChange(Sender: TObject);
begin
  UpdateSslControls;
end;

procedure TDlgConnProps.btnBrowseFileClick(Sender: TObject);
begin
  dlgOpenFile.Title := 'Pilih File Database SQLite';
  dlgOpenFile.Filter := 'SQLite Database (*.db;*.sqlite;*.sqlite3)|*.db;*.sqlite;*.sqlite3|Semua File (*.*)|*.*';
  if Trim(edtHost.Text) <> '' then
    dlgOpenFile.FileName := Trim(edtHost.Text);

  if dlgOpenFile.Execute then
  begin
    edtHost.Text := dlgOpenFile.FileName;
    if Trim(edtDatabase.Text) = '' then
      edtDatabase.Text := ChangeFileExt(ExtractFileName(dlgOpenFile.FileName), '');
    if Trim(edtConnName.Text) = '' then
      edtConnName.Text := ChangeFileExt(ExtractFileName(dlgOpenFile.FileName), '');
  end;
end;

procedure TDlgConnProps.btnBrowseSshKeyClick(Sender: TObject);
begin
  dlgOpenFile.Title := 'Pilih Private Key SSH';
  dlgOpenFile.Filter := 'SSH Private Key (*.pem;*.key;id_*)|*.pem;*.key;id_*|Semua File (*.*)|*.*';
  if Trim(edtSshKeyPath.Text) <> '' then
    dlgOpenFile.FileName := Trim(edtSshKeyPath.Text);

  if dlgOpenFile.Execute then
    edtSshKeyPath.Text := dlgOpenFile.FileName;
end;

function TDlgConnProps.ValidateInputs(out AErrMsg: string): Boolean;
var
  Eng: TDbEngineType;
begin
  Result := False;
  AErrMsg := '';
  Eng := GetSelectedEngine;

  if Trim(edtConnName.Text) = '' then
  begin
    AErrMsg := 'Nama koneksi tidak boleh kosong.';
    pcConnProps.ActivePage := tsGeneral;
    edtConnName.SetFocus;
    Exit;
  end;

  if Trim(edtHost.Text) = '' then
  begin
    if Eng = deSQLite then
      AErrMsg := 'Path file database SQLite tidak boleh kosong (atau ketik :memory:).'
    else
      AErrMsg := 'Host / alamat server database tidak boleh kosong.';
    pcConnProps.ActivePage := tsGeneral;
    edtHost.SetFocus;
    Exit;
  end;

  if (Eng <> deSQLite) and chkSshEnabled.Checked then
  begin
    if Trim(edtSshHost.Text) = '' then
    begin
      AErrMsg := 'SSH Host wajib diisi saat SSH Tunnel diaktifkan.';
      pcConnProps.ActivePage := tsSsh;
      edtSshHost.SetFocus;
      Exit;
    end;
    if Trim(edtSshUser.Text) = '' then
    begin
      AErrMsg := 'SSH Username wajib diisi saat SSH Tunnel diaktifkan.';
      pcConnProps.ActivePage := tsSsh;
      edtSshUser.SetFocus;
      Exit;
    end;
  end;

  Result := True;
end;

function TDlgConnProps.BuildProfileFromUi: TConnProfile;
var
  Eng: TDbEngineType;
begin
  Result := FProfile;
  Eng := GetSelectedEngine;

  Result.Name               := Trim(edtConnName.Text);
  Result.Engine             := Eng;
  Result.EnvType            := GetSelectedEnv;
  Result.TabColor           := Cardinal(btnTabColor.ButtonColor);
  Result.Host               := Trim(edtHost.Text);
  Result.Port               := Word(sePort.Value);
  Result.Database           := Trim(edtDatabase.Text);
  Result.Schema             := Trim(edtSchema.Text);
  Result.Username           := Trim(edtUsername.Text);
  Result.TransientPassword  := edtPassword.Text;
  Result.UseSSL             := (Eng <> deSQLite) and chkUseSsl.Checked;
  if cmbSslMode.ItemIndex >= 0 then
    Result.SSLMode          := cmbSslMode.Items[cmbSslMode.ItemIndex]
  else
    Result.SSLMode          := 'prefer';
  Result.TimeoutSec         := seTimeoutSec.Value;
  Result.Notes              := memNotes.Text;

  Result.Ssh.Enabled        := (Eng <> deSQLite) and chkSshEnabled.Checked;
  Result.Ssh.Host           := Trim(edtSshHost.Text);
  Result.Ssh.Port           := Word(seSshPort.Value);
  Result.Ssh.Username       := Trim(edtSshUser.Text);
  Result.Ssh.PrivateKeyPath := Trim(edtSshKeyPath.Text);
  Result.Ssh.LocalBindPort  := Word(seSshLocalPort.Value);
  Result.Ssh.UsePassword    := Result.Ssh.Enabled and chkSshUsePass.Checked;
end;

procedure TDlgConnProps.LoadFromProfile(const AProfile: TConnProfile);
var
  SavedPass, SavedSshPass: string;
  SslIdx: Integer;
begin
  FLoading := True;
  try
    FProfile := AProfile;

    edtConnName.Text := AProfile.Name;
    case AProfile.Engine of
      deSQLite:     cmbEngine.ItemIndex := 0;
      deMySQL:      cmbEngine.ItemIndex := 1;
      deMariaDB:    cmbEngine.ItemIndex := 2;
      dePostgreSQL: cmbEngine.ItemIndex := 3;
    else
      cmbEngine.ItemIndex := 0;
    end;

    case AProfile.EnvType of
      envStaging:    cmbEnvType.ItemIndex := 1;
      envProduction: cmbEnvType.ItemIndex := 2;
    else
      cmbEnvType.ItemIndex := 0;
    end;

    edtHost.Text     := AProfile.Host;
    if AProfile.Port > 0 then
      sePort.Value   := AProfile.Port
    else
      sePort.Value   := DefaultPortForEngine(AProfile.Engine);
    edtDatabase.Text := AProfile.Database;
    edtSchema.Text   := AProfile.Schema;
    edtUsername.Text := AProfile.Username;
    memNotes.Text    := AProfile.Notes;

    if AProfile.TimeoutSec > 0 then
      seTimeoutSec.Value := AProfile.TimeoutSec
    else
      seTimeoutSec.Value := AppConfig.Query.DefaultTimeoutSec;

    if AProfile.TabColor <> 0 then
    begin
      btnTabColor.ButtonColor := TColor(AProfile.TabColor);
      FUserPickedColor := (AProfile.TabColor <> GetDefaultColorForEnv(AProfile.EnvType));
    end
    else
    begin
      btnTabColor.ButtonColor := TColor(GetDefaultColorForEnv(AProfile.EnvType));
      FUserPickedColor := False;
    end;

    // Muat password dari Windows Credential Manager bila profil sudah ada
    SavedPass := AProfile.TransientPassword;
    if (SavedPass = '') and (Trim(AProfile.Id) <> '') then
      TWinCredVault.LoadDbPassword(AProfile.Id, SavedPass);
    edtPassword.Text := SavedPass;
    chkSavePassword.Checked := True;

    // SSH Tunnel
    chkSshEnabled.Checked := AProfile.Ssh.Enabled;
    edtSshHost.Text       := AProfile.Ssh.Host;
    if AProfile.Ssh.Port > 0 then
      seSshPort.Value     := AProfile.Ssh.Port
    else
      seSshPort.Value     := 22;
    edtSshUser.Text       := AProfile.Ssh.Username;
    edtSshKeyPath.Text    := AProfile.Ssh.PrivateKeyPath;
    seSshLocalPort.Value  := AProfile.Ssh.LocalBindPort;
    chkSshUsePass.Checked := AProfile.Ssh.UsePassword;

    SavedSshPass := '';
    if AProfile.Ssh.UsePassword and (Trim(AProfile.Id) <> '') then
      TWinCredVault.LoadSshPassword(AProfile.Id, SavedSshPass);
    edtSshPass.Text := SavedSshPass;

    // SSL
    chkUseSsl.Checked := AProfile.UseSSL;
    SslIdx := cmbSslMode.Items.IndexOf(LowerCase(Trim(AProfile.SSLMode)));
    if SslIdx >= 0 then
      cmbSslMode.ItemIndex := SslIdx
    else
      cmbSslMode.ItemIndex := 2; // 'prefer'

    UpdateEngineControls(False);
  finally
    FLoading := False;
  end;
end;

procedure TDlgConnProps.btnTestConnClick(Sender: TObject);
var
  TestProf: TConnProfile;
  SrvVer, ErrMsg: string;
  PrevCursor: TCursor;
begin
  if not ValidateInputs(ErrMsg) then
  begin
    MessageDlg('Validasi Koneksi', ErrMsg, mtWarning, [mbOK], 0);
    Exit;
  end;

  TestProf := BuildProfileFromUi;
  lblTestStatus.Font.Color := TColor(LightStyle.Palette.TextSecondary);
  lblTestStatus.Caption := 'Menguji koneksi...';
  btnTestConn.Enabled := False;
  PrevCursor := Screen.Cursor;
  Screen.Cursor := crHourGlass;
  Application.ProcessMessages;
  try
    if TDbDriverFactory.TestConnection(TestProf, SrvVer, ErrMsg) then
    begin
      lblTestStatus.Font.Color := TColor(LightStyle.Palette.EnvDevFg);
      lblTestStatus.Caption := 'Berhasil: ' + SrvVer;
      AudioMgr.PlayQueryDone;
    end
    else
    begin
      lblTestStatus.Font.Color := TColor(LightStyle.Palette.EnvProdFg);
      lblTestStatus.Caption := 'Koneksi gagal.';
      AudioMgr.PlayQueryError;
      MessageDlg('Uji Koneksi Gagal', ErrMsg, mtError, [mbOK], 0);
    end;
  finally
    Screen.Cursor := PrevCursor;
    btnTestConn.Enabled := True;
  end;
end;

procedure TDlgConnProps.btnSaveClick(Sender: TObject);
var
  ErrMsg: string;
begin
  if not ValidateInputs(ErrMsg) then
  begin
    MessageDlg('Validasi Koneksi', ErrMsg, mtWarning, [mbOK], 0);
    Exit;
  end;

  FProfile := BuildProfileFromUi;
  ModalResult := mrOk;
end;

procedure TDlgConnProps.PersistCredentials(const AConnId: string);
begin
  if Trim(AConnId) = '' then
    Exit;

  if (FProfile.Engine <> deSQLite) and chkSavePassword.Checked and (FProfile.TransientPassword <> '') then
    TWinCredVault.SaveDbPassword(AConnId, FProfile.Username, FProfile.TransientPassword)
  else
    TWinCredVault.DeleteDbPassword(AConnId);

  if FProfile.Ssh.Enabled and FProfile.Ssh.UsePassword and (edtSshPass.Text <> '') then
    TWinCredVault.SaveSshPassword(AConnId, FProfile.Ssh.Username, edtSshPass.Text)
  else
    TWinCredVault.DeleteSshPassword(AConnId);
end;

class function TDlgConnProps.ExecuteEdit(AOwner: TComponent;
  var AProfile: TConnProfile; out ASavePasswordToVault: Boolean;
  out ASshPassword: string): Boolean;
var
  Dlg: TDlgConnProps;
begin
  Result := False;
  ASavePasswordToVault := False;
  ASshPassword := '';

  Dlg := TDlgConnProps.Create(AOwner);
  try
    if Trim(AProfile.Id) = '' then
      Dlg.Caption := 'Koneksi Database Baru'
    else
      Dlg.Caption := 'Properti Koneksi - ' + AProfile.Name;

    Dlg.LoadFromProfile(AProfile);
    if Dlg.ShowModal = mrOk then
    begin
      AProfile             := Dlg.Profile;
      ASavePasswordToVault := Dlg.chkSavePassword.Checked;
      ASshPassword         := Dlg.edtSshPass.Text;
      if Trim(AProfile.Id) <> '' then
        Dlg.PersistCredentials(AProfile.Id);
      Result := True;
    end;
  finally
    Dlg.Free;
  end;
end;

end.

