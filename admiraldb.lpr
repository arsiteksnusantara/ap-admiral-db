program admiraldb;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  {$IFDEF HASAMIGA}
  athreads,
  {$ENDIF}
  Interfaces, // wajib untuk LCL widgetset (Win32)
  Forms, uMainForm, uDrvMariaMysql, uDrvPostgres, uDrvSqlite, uDialectBase,
  uDialectMariaDb, uDialectMysql, uDialectPostgres, uDialectSqlite, uAppConfig,
  uAppConstants, uAudioManager, uDbInterfaces, uDbTypes, uLocalization,
  uPagedBuffer, uSafetyGuard, uSqlTokenizer, uSshTunnel, uWinCredVault,
  uWorkspaceStore, uLibBass, uLibMariaDb, uLibPq, uLibSqlite3;

{$R *.res}

begin
  RequireDerivedFormResource := True;
  Application.Title:='AdmiralDb';
  Application.Scaled:=True;
  Application.Initialize;
  Application.CreateForm(TMainForm, MainForm);
  Application.Run;
end.

