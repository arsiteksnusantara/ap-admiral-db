unit uSshTunnel;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Windows, WinSock2, Process,
  uAppConstants, uAppConfig, uDbTypes;

type
  // =========================================================================
  // PENGELOLA SSH PORT-FORWARDING TUNNEL (OPENSSH WIN64 NATIVE)
  // Membungkus ssh.exe (-N -L) secara non-blokir tanpa jendela konsol
  // =========================================================================
  TSshTunnel = class
  private
    FProcess: TProcess;
    FConfig: TSshConfig;
    FRemoteHost: string;
    FRemotePort: Word;
    FLocalPort: Word;
    FLastError: string;
    FActive: Boolean;

    function ReadStderrNonBlocking: string;
    class function FindFreeLocalPort: Word;
    class function ProbeLocalPort(APort: Word; ATimeoutMs: Integer = 150): Boolean;
  public
    constructor Create;
    destructor Destroy; override;

    // Memulai tunnel lokal (127.0.0.1:FLocalPort -> ARemoteHost:ARemotePort)
    function Start(const ASshCfg: TSshConfig; const ARemoteHost: string;
      ARemotePort: Word; AConnectTimeoutMs: Integer = 10000): Boolean;
    procedure Stop;
    function IsRunning: Boolean;

    property Active: Boolean read FActive;
    property LocalPort: Word read FLocalPort;
    property LastError: string read FLastError;
  end;

implementation

var
  GWsaInitialized: Boolean = False;

procedure EnsureWinsock;
var
  WsaData: TWSAData;
begin
  if not GWsaInitialized then
    GWsaInitialized := (WSAStartup(MAKEWORD(2, 2), WsaData) = 0);
end;

{ TSshTunnel }

constructor TSshTunnel.Create;
begin
  inherited Create;
  FProcess := nil;
  FLocalPort := 0;
  FActive := False;
  FLastError := '';
end;

destructor TSshTunnel.Destroy;
begin
  Stop;
  inherited Destroy;
end;

class function TSshTunnel.FindFreeLocalPort: Word;
var
  Sock: TSocket;
  Addr: TSockAddrIn;
  AddrLen: LongInt;
begin
  Result := 0;
  EnsureWinsock;

  Sock := socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  if Sock = INVALID_SOCKET then
    Exit;

  try
    Addr := Default(TSockAddrIn);
    Addr.sin_family := AF_INET;
    Addr.sin_addr.s_addr := inet_addr('127.0.0.1');
    Addr.sin_port := 0; // Minta OS mengalokasikan port ephemeral yang kosong

    if bind(Sock, PSockAddr(@Addr), SizeOf(Addr)) = 0 then
    begin
      AddrLen := SizeOf(Addr);
      if getsockname(Sock, PSockAddr(@Addr), AddrLen) = 0 then
        Result := ntohs(Addr.sin_port);
    end;
  finally
    closesocket(Sock);
  end;
end;

class function TSshTunnel.ProbeLocalPort(APort: Word;
  ATimeoutMs: Integer): Boolean;
var
  Sock: TSocket;
  Addr: TSockAddrIn;
  NonBlock: u_long;
  WriteFds, ExceptFds: TFDSet;
  TV: TTimeVal;
  Res: LongInt;
begin
  Result := False;
  if APort = 0 then
    Exit;

  EnsureWinsock;
  Sock := socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  if Sock = INVALID_SOCKET then
    Exit;

  try
    // Mode non-blocking agar probe tidak menggantung saat tunnel belum siap
    NonBlock := 1;
    if ioctlsocket(Sock, FIONBIO, NonBlock) <> 0 then
      Exit;

    Addr := Default(TSockAddrIn);
    Addr.sin_family := AF_INET;
    Addr.sin_addr.s_addr := inet_addr('127.0.0.1');
    Addr.sin_port := htons(APort);

    Res := connect(Sock, PSockAddr(@Addr), SizeOf(Addr));
    if Res = 0 then
      Exit(True);

    if WSAGetLastError <> WSAEWOULDBLOCK then
      Exit(False);

    FD_ZERO(WriteFds);
    FD_ZERO(ExceptFds);
    FD_SET(Sock, WriteFds);
    FD_SET(Sock, ExceptFds);

    TV.tv_sec := ATimeoutMs div 1000;
    TV.tv_usec := (ATimeoutMs mod 1000) * 1000;

    Res := select(0, nil, @WriteFds, @ExceptFds, @TV);
    Result := (Res > 0) and (FD_ISSET(Sock, WriteFds)) and (not FD_ISSET(Sock, ExceptFds));
  finally
    closesocket(Sock);
  end;
end;

function TSshTunnel.ReadStderrNonBlocking: string;
var
  Avail: DWord;
  Buf: RawByteString;
  BytesRead: LongInt;
begin
  Result := '';
  if (FProcess = nil) or (FProcess.Stderr = nil) then
    Exit;

  Avail := FProcess.Stderr.NumBytesAvailable;
  if Avail = 0 then
    Exit;

  SetLength(Buf, Avail);
  BytesRead := FProcess.Stderr.Read(Buf[1], Avail);
  if BytesRead > 0 then
  begin
    SetLength(Buf, BytesRead);
    Result := Trim(string(Buf));
  end;
end;

function TSshTunnel.Start(const ASshCfg: TSshConfig; const ARemoteHost: string;
  ARemotePort: Word; AConnectTimeoutMs: Integer): Boolean;
var
  SshExe, ForwardSpec, TargetSpec, ErrText: string;
  StartTick: QWord;
  PortToUse: Word;
begin
  Stop;
  Result := False;
  FLastError := '';

  if not ASshCfg.Enabled then
  begin
    FLastError := 'SSH tunnel tidak diaktifkan pada profil koneksi.';
    Exit;
  end;

  SshExe := Trim(AppConfig.Paths.SshClientPath);
  if SshExe = '' then
    SshExe := DEFAULT_SSH_EXE;

  if not FileExists(SshExe) then
  begin
    FLastError := 'OpenSSH client tidak ditemukan: ' + SshExe;
    Exit;
  end;

  if Trim(ASshCfg.Host) = '' then
  begin
    FLastError := 'Host SSH tidak boleh kosong.';
    Exit;
  end;

  PortToUse := ASshCfg.LocalBindPort;
  if PortToUse = 0 then
    PortToUse := FindFreeLocalPort;

  if PortToUse = 0 then
  begin
    FLastError := 'Gagal mengalokasikan port TCP lokal untuk SSH tunnel.';
    Exit;
  end;

  FConfig := ASshCfg;
  FRemoteHost := ARemoteHost;
  FRemotePort := ARemotePort;
  FLocalPort := PortToUse;

  ForwardSpec := Format('127.0.0.1:%d:%s:%d', [FLocalPort, ARemoteHost, ARemotePort]);
  if Trim(ASshCfg.Username) <> '' then
    TargetSpec := ASshCfg.Username + '@' + ASshCfg.Host
  else
    TargetSpec := ASshCfg.Host;

  FProcess := TProcess.Create(nil);
  try
    FProcess.Executable := SshExe;
    FProcess.Options := [poNoConsole, poUsePipes];
    FProcess.ShowWindow := swoHIDE;

    // Parameter ketat agar ssh.exe stabil di latar belakang tanpa prompt interaktif
    FProcess.Parameters.Add('-N');
    FProcess.Parameters.Add('-T');
    FProcess.Parameters.Add('-o');
    FProcess.Parameters.Add('ExitOnForwardFailure=yes');
    FProcess.Parameters.Add('-o');
    FProcess.Parameters.Add('ServerAliveInterval=30');
    FProcess.Parameters.Add('-o');
    FProcess.Parameters.Add('ServerAliveCountMax=3');
    FProcess.Parameters.Add('-o');
    FProcess.Parameters.Add('StrictHostKeyChecking=accept-new');
    FProcess.Parameters.Add('-o');
    FProcess.Parameters.Add('BatchMode=yes');

    if Trim(ASshCfg.PrivateKeyPath) <> '' then
    begin
      FProcess.Parameters.Add('-i');
      FProcess.Parameters.Add(ASshCfg.PrivateKeyPath);
    end;

    if ASshCfg.Port > 0 then
    begin
      FProcess.Parameters.Add('-p');
      FProcess.Parameters.Add(IntToStr(ASshCfg.Port));
    end;

    FProcess.Parameters.Add('-L');
    FProcess.Parameters.Add(ForwardSpec);
    FProcess.Parameters.Add(TargetSpec);

    FProcess.Execute;

    // Tunggu hingga port lokal mulai menerima koneksi atau proses gagal lebih awal
    StartTick := GetTickCount64;
    while (GetTickCount64 - StartTick) < QWord(AConnectTimeoutMs) do
    begin
      if not FProcess.Running then
      begin
        ErrText := ReadStderrNonBlocking;
        if ErrText = '' then
          ErrText := Format('Proses SSH berhenti (exit code %d).', [FProcess.ExitStatus]);
        FLastError := ErrText;
        Stop;
        Exit(False);
      end;

      if ProbeLocalPort(FLocalPort, 120) then
      begin
        FActive := True;
        Exit(True);
      end;

      Sleep(60);
    end;

    ErrText := ReadStderrNonBlocking;
    if ErrText <> '' then
      FLastError := ErrText
    else
      FLastError := 'Timeout menunggu SSH tunnel aktif pada port lokal ' + IntToStr(FLocalPort);
    Stop;
  except
    on E: Exception do
    begin
      FLastError := E.Message;
      Stop;
    end;
  end;
end;

procedure TSshTunnel.Stop;
begin
  FActive := False;
  if FProcess <> nil then
  begin
    try
      if FProcess.Running then
        FProcess.Terminate(0);
    except
      // Abaikan kegagalan terminasi jika proses sudah keluar
    end;
    FreeAndNil(FProcess);
  end;
  FLocalPort := 0;
end;

function TSshTunnel.IsRunning: Boolean;
begin
  Result := FActive and (FProcess <> nil) and FProcess.Running;
  if not Result then
    FActive := False;
end;

finalization
  if GWsaInitialized then
  begin
    WSACleanup;
    GWsaInitialized := False;
  end;

end.

