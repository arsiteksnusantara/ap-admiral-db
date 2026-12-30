unit uDrvFactory;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Windows,
  uDbTypes, uDbInterfaces,
  uDrvSqlite, uDrvMariaMysql, uDrvPostgres,
  uDialectSqlite, uDialectMysql, uDialectMariaDb, uDialectPostgres,
  uLibSqlite3, uLibMariaDb, uLibPq;

type
  // =========================================================================
  // PABRIK DRIVER & DIALEK DBMS (PURE FPC, WIN64, THREAD-SAFE)
  // Mengabstraksi instansiasi driver native & caching dialek stateless
  // =========================================================================
  TDbDriverFactory = class
  public
    // Instansiasi koneksi baru sesuai jenis engine
    class function CreateConnection(AEngine: TDbEngineType): IDbConnection;

    // Instansiasi sekaligus menghubungkan sesuai profil
    class function CreateAndConnect(const AProfile: TConnProfile): IDbConnection;

    // Instansiasi dialek baru atau ambil instance cached (stateless, O(1))
    class function CreateDialect(AEngine: TDbEngineType): IDbDialect;
    class function GetDialect(AEngine: TDbEngineType): IDbDialect;

    // Verifikasi ketersediaan & pemuatan DLL native untuk engine tertentu
    class function IsDriverAvailable(AEngine: TDbEngineType;
      out AErrorMsg: string): Boolean;

    // Uji koneksi singkat (untuk tombol "Test Connection" pada dialog profil)
    class function TestConnection(const AProfile: TConnProfile;
      out AServerVersion, AErrorMsg: string): Boolean;
  end;

implementation

var
  GDialectLock: TRTLCriticalSection;
  GDialects: array[TDbEngineType] of IDbDialect;

{ TDbDriverFactory }

class function TDbDriverFactory.CreateConnection(
  AEngine: TDbEngineType): IDbConnection;
begin
  case AEngine of
    deSQLite:
      Result := TSqliteConnection.Create;
    deMySQL, deMariaDB:
      Result := TMariaMysqlConnection.Create;
    dePostgreSQL:
      Result := TPostgresConnection.Create;
  else
    raise EDbException.CreateDb('Engine DBMS tidak didukung: ' + DbEngineToStr(AEngine));
  end;
end;

class function TDbDriverFactory.CreateAndConnect(
  const AProfile: TConnProfile): IDbConnection;
begin
  Result := CreateConnection(AProfile.Engine);
  try
    Result.Connect(AProfile);
  except
    Result := nil;
    raise;
  end;
end;

class function TDbDriverFactory.CreateDialect(
  AEngine: TDbEngineType): IDbDialect;
begin
  case AEngine of
    deSQLite:     Result := TSqliteDialect.Create;
    deMySQL:      Result := TMysqlDialect.Create(deMySQL);
    deMariaDB:    Result := TMariaDbDialect.Create;
    dePostgreSQL: Result := TPostgresDialect.Create;
  else
    raise EDbException.CreateDb('Dialek DBMS tidak didukung: ' + DbEngineToStr(AEngine));
  end;
end;

class function TDbDriverFactory.GetDialect(
  AEngine: TDbEngineType): IDbDialect;
begin
  EnterCriticalSection(GDialectLock);
  try
    if GDialects[AEngine] = nil then
      GDialects[AEngine] := CreateDialect(AEngine);
    Result := GDialects[AEngine];
  finally
    LeaveCriticalSection(GDialectLock);
  end;
end;

class function TDbDriverFactory.IsDriverAvailable(AEngine: TDbEngineType;
  out AErrorMsg: string): Boolean;
begin
  AErrorMsg := '';
  case AEngine of
    deSQLite:
      begin
        Result := IsSqlite3Loaded or LoadSqlite3Library;
        if not Result then
          AErrorMsg := GetSqlite3LastLoadError;
      end;
    deMySQL, deMariaDB:
      begin
        Result := IsMariaDbLoaded or LoadMariaDbLibrary;
        if not Result then
          AErrorMsg := GetMariaDbLastLoadError;
      end;
    dePostgreSQL:
      begin
        Result := IsLibPqLoaded or LoadLibPqLibrary;
        if not Result then
          AErrorMsg := GetLibPqLastLoadError;
      end;
  else
    Result := False;
    AErrorMsg := 'Engine DBMS tidak dikenal.';
  end;
end;

class function TDbDriverFactory.TestConnection(const AProfile: TConnProfile;
  out AServerVersion, AErrorMsg: string): Boolean;
var
  Conn: IDbConnection;
begin
  Result := False;
  AServerVersion := '';
  AErrorMsg := '';

  try
    Conn := CreateConnection(AProfile.Engine);
    try
      Conn.Connect(AProfile);
      if Conn.Ping then
      begin
        AServerVersion := Conn.GetServerVersion;
        Result := True;
      end
      else
        AErrorMsg := 'Koneksi terbuka namun ping ke server gagal.';
    finally
      if Conn <> nil then
        Conn.Disconnect;
    end;
  except
    on E: Exception do
    begin
      Result := False;
      AErrorMsg := E.Message;
    end;
  end;
end;

var
  GEng: TDbEngineType;

initialization
  InitCriticalSection(GDialectLock);
  for GEng := Low(TDbEngineType) to High(TDbEngineType) do
    GDialects[GEng] := nil;

finalization
  for GEng := Low(TDbEngineType) to High(TDbEngineType) do
    GDialects[GEng] := nil;
  DoneCriticalSection(GDialectLock);

end.

