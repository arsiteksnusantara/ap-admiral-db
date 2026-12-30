unit uWinCredVault;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Windows, uAppConstants;

type
  // =========================================================================
  // WRAPPER WINDOWS CREDENTIAL MANAGER (ADVAPI32.DLL) - WIN64 NATIVE
  // Menyimpan password DB & SSH secara terenkripsi per profil user Windows
  // =========================================================================
  TWinCredVault = class
  public
    class function BuildTargetName(const AConnId: string;
      const ASuffix: string = 'db'): string; inline;

    // Operasi dasar Generic Credential
    class function SaveSecret(const ATargetName, AUsername,
      ASecret: string): Boolean;
    class function LoadSecret(const ATargetName: string;
      out AUsername, ASecret: string): Boolean;
    class function LoadPassword(const ATargetName: string;
      out ASecret: string): Boolean; inline;
    class function DeleteSecret(const ATargetName: string): Boolean;

    // Wrapper praktis untuk password koneksi DBMS & SSH Tunnel
    class function SaveDbPassword(const AConnId, AUsername,
      APassword: string): Boolean; inline;
    class function LoadDbPassword(const AConnId: string;
      out APassword: string): Boolean; inline;
    class function DeleteDbPassword(const AConnId: string): Boolean; inline;

    class function SaveSshPassword(const AConnId, AUsername,
      APassword: string): Boolean; inline;
    class function LoadSshPassword(const AConnId: string;
      out APassword: string): Boolean; inline;
    class function DeleteSshPassword(const AConnId: string): Boolean; inline;

    // Hapus seluruh kredensial terkait satu koneksi saat profil dihapus
    class procedure DeleteAllForConnection(const AConnId: string);
  end;

implementation

const
  CRED_TYPE_GENERIC             = 1;
  CRED_PERSIST_LOCAL_MACHINE    = 2;
  CRED_MAX_CREDENTIAL_BLOB_SIZE = 2560; // 5 * 512 bytes (batas resmi WinAPI)
  ERROR_NOT_FOUND               = 1168; // Win32 error: Element not found
  ADVAPI32_DLL                  = 'advapi32.dll';

type
  PCREDENTIAL_ATTRIBUTEW = ^TCREDENTIAL_ATTRIBUTEW;
  TCREDENTIAL_ATTRIBUTEW = record
    Keyword: LPWSTR;
    Flags: DWORD;
    ValueSize: DWORD;
    Value: PByte;
  end;

  // Alignment alami (non-packed) sesuai layout struct CREDENTIALW di x86_64-win64
  PCREDENTIALW = ^TCREDENTIALW;
  TCREDENTIALW = record
    Flags: DWORD;
    CredType: DWORD;
    TargetName: LPWSTR;
    Comment: LPWSTR;
    LastWritten: TFileTime;
    CredentialBlobSize: DWORD;
    CredentialBlob: PByte;
    Persist: DWORD;
    AttributeCount: DWORD;
    Attributes: PCREDENTIAL_ATTRIBUTEW;
    TargetAlias: LPWSTR;
    UserName: LPWSTR;
  end;

function CredWriteW(Credential: PCREDENTIALW; Flags: DWORD): BOOL;
  stdcall; external ADVAPI32_DLL name 'CredWriteW';

function CredReadW(TargetName: LPCWSTR; CredType: DWORD; Flags: DWORD;
  out Credential: PCREDENTIALW): BOOL;
  stdcall; external ADVAPI32_DLL name 'CredReadW';

function CredDeleteW(TargetName: LPCWSTR; CredType: DWORD;
  Flags: DWORD): BOOL;
  stdcall; external ADVAPI32_DLL name 'CredDeleteW';

procedure CredFree(Buffer: Pointer);
  stdcall; external ADVAPI32_DLL name 'CredFree';

// Pembersihan memori aman agar sisa password tidak tertinggal di RAM
procedure SecureWipeUnicode(var AStr: UnicodeString);
begin
  if Length(AStr) > 0 then
  begin
    UniqueString(AStr);
    FillChar(AStr[1], Length(AStr) * SizeOf(WideChar), 0);
    AStr := '';
  end;
end;

{ TWinCredVault }

class function TWinCredVault.BuildTargetName(const AConnId: string;
  const ASuffix: string): string; inline;
begin
  Result := APP_CRED_PREFIX + Trim(AConnId) + ':' + LowerCase(Trim(ASuffix));
end;

class function TWinCredVault.SaveSecret(const ATargetName, AUsername,
  ASecret: string): Boolean;
var
  Cred: TCREDENTIALW;
  WTarget, WUser, WSecret, WComment: UnicodeString;
  BlobSize: DWORD;
begin
  Result := False;
  if Trim(ATargetName) = '' then
    Exit;

  WTarget  := UTF8Decode(ATargetName);
  WUser    := UTF8Decode(AUsername);
  WSecret  := UTF8Decode(ASecret);
  WComment := UTF8Decode(APP_NAME + ' Stored Credential');

  try
    BlobSize := Length(WSecret) * SizeOf(WideChar);
    if BlobSize > CRED_MAX_CREDENTIAL_BLOB_SIZE then
      Exit;

    Cred := Default(TCREDENTIALW);
    Cred.CredType           := CRED_TYPE_GENERIC;
    Cred.TargetName         := PWideChar(WTarget);
    Cred.Comment            := PWideChar(WComment);
    Cred.CredentialBlobSize := BlobSize;
    if BlobSize > 0 then
      Cred.CredentialBlob   := PByte(@WSecret[1]);
    Cred.Persist            := CRED_PERSIST_LOCAL_MACHINE;
    if WUser <> '' then
      Cred.UserName         := PWideChar(WUser);

    Result := CredWriteW(@Cred, 0);
  finally
    SecureWipeUnicode(WSecret);
  end;
end;

class function TWinCredVault.LoadSecret(const ATargetName: string;
  out AUsername, ASecret: string): Boolean;
var
  PCred: PCREDENTIALW;
  WTarget, WSecret: UnicodeString;
  CharCount: SizeUInt;
begin
  Result := False;
  AUsername := '';
  ASecret := '';

  if Trim(ATargetName) = '' then
    Exit;

  WTarget := UTF8Decode(ATargetName);
  PCred := nil;

  if not CredReadW(PWideChar(WTarget), CRED_TYPE_GENERIC, 0, PCred) then
    Exit;

  WSecret := '';
  try
    if PCred^.UserName <> nil then
      AUsername := UTF8Encode(UnicodeString(PCred^.UserName));

    if (PCred^.CredentialBlob <> nil) and (PCred^.CredentialBlobSize >= SizeOf(WideChar)) then
    begin
      CharCount := PCred^.CredentialBlobSize div SizeOf(WideChar);
      SetLength(WSecret, CharCount);
      Move(PCred^.CredentialBlob^, WSecret[1], CharCount * SizeOf(WideChar));
      ASecret := UTF8Encode(WSecret);
    end;

    Result := True;
  finally
    SecureWipeUnicode(WSecret);
    if PCred <> nil then
      CredFree(PCred);
  end;
end;

class function TWinCredVault.LoadPassword(const ATargetName: string;
  out ASecret: string): Boolean; inline;
var
  DummyUser: string;
begin
  Result := LoadSecret(ATargetName, DummyUser, ASecret);
end;

class function TWinCredVault.DeleteSecret(const ATargetName: string): Boolean;
var
  WTarget: UnicodeString;
begin
  Result := False;
  if Trim(ATargetName) = '' then
    Exit;

  WTarget := UTF8Decode(ATargetName);
  Result := CredDeleteW(PWideChar(WTarget), CRED_TYPE_GENERIC, 0);
  // Dianggap berhasil jika entri memang sudah tidak ada di vault
  if (not Result) and (GetLastError = ERROR_NOT_FOUND) then
    Result := True;
end;

class function TWinCredVault.SaveDbPassword(const AConnId, AUsername,
  APassword: string): Boolean; inline;
begin
  Result := SaveSecret(BuildTargetName(AConnId, 'db'), AUsername, APassword);
end;

class function TWinCredVault.LoadDbPassword(const AConnId: string;
  out APassword: string): Boolean; inline;
begin
  Result := LoadPassword(BuildTargetName(AConnId, 'db'), APassword);
end;

class function TWinCredVault.DeleteDbPassword(const AConnId: string): Boolean; inline;
begin
  Result := DeleteSecret(BuildTargetName(AConnId, 'db'));
end;

class function TWinCredVault.SaveSshPassword(const AConnId, AUsername,
  APassword: string): Boolean; inline;
begin
  Result := SaveSecret(BuildTargetName(AConnId, 'ssh'), AUsername, APassword);
end;

class function TWinCredVault.LoadSshPassword(const AConnId: string;
  out APassword: string): Boolean; inline;
begin
  Result := LoadPassword(BuildTargetName(AConnId, 'ssh'), APassword);
end;

class function TWinCredVault.DeleteSshPassword(const AConnId: string): Boolean; inline;
begin
  Result := DeleteSecret(BuildTargetName(AConnId, 'ssh'));
end;

class procedure TWinCredVault.DeleteAllForConnection(const AConnId: string);
begin
  DeleteDbPassword(AConnId);
  DeleteSshPassword(AConnId);
end;

end.
