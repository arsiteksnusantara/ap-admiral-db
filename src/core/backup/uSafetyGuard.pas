unit uSafetyGuard;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, uDbTypes, uAppConfig, uSqlTokenizer;

type
  // =========================================================================
  // PELINDUNG EKSEKUSI SQL PRODUKSI (PURE FPC, ZERO LCL)
  // Mendeteksi perintah destruktif (DROP/TRUNCATE/ALTER DROP) serta
  // UPDATE/DELETE tanpa klausa WHERE sebelum dikirim ke worker thread
  // =========================================================================
  TSafetyGuard = class
  private
    class function AnalyzeSingleStatement(const AStmt: string;
      AEngine: TDbEngineType): TSafetyCheckResult;
    class function RiskPriority(ARisk: TSafetyRiskLevel): Integer; inline;
  public
    // Analisis murni terhadap SQL tanpa mempertimbangkan lingkungan koneksi
    class function AnalyzeSql(const ASql: string;
      AEngine: TDbEngineType): TSafetyCheckResult;

    // Evaluasi keamanan lengkap berdasarkan profil koneksi & pengaturan AppConfig
    class function CheckExecutionSafety(const ASql: string;
      const AProfile: TConnProfile): TSafetyCheckResult;

    // Utilitas validasi input konfirmasi nama database (dialog produksi)
    class function GetConfirmationTargetName(const AProfile: TConnProfile): string; inline;
    class function VerifyConfirmationInput(const AProfile: TConnProfile;
      const AUserInput: string): Boolean; inline;
  end;

implementation

{ TSafetyGuard }

class function TSafetyGuard.RiskPriority(ARisk: TSafetyRiskLevel): Integer; inline;
begin
  case ARisk of
    srNone:              Result := 0;
    srWarnNoWhere:       Result := 1;
    srDangerDestructive: Result := 2;
  else
    Result := 0;
  end;
end;

class function TSafetyGuard.AnalyzeSingleStatement(const AStmt: string;
  AEngine: TDbEngineType): TSafetyCheckResult;
var
  Tokens: TSqlTokenArray;
  I, N, Depth, VerbIdx: SizeInt;
  Verb, TokUpper: string;
  HasWhere: Boolean;
begin
  Result := Default(TSafetyCheckResult);
  Result.RiskLevel := srNone;

  Tokens := TSqlTokenizer.Tokenize(AStmt, True, AEngine);
  N := Length(Tokens);
  if N = 0 then
    Exit;

  if Tokens[0].Kind <> stkWord then
    Exit;

  VerbIdx := 0;
  Verb := Tokens[0].UpperValue;

  // Tangani CTE (WITH ... UPDATE/DELETE ...) dengan melompati blok tanda kurung
  if Verb = 'WITH' then
  begin
    Depth := 0;
    Verb := '';
    for I := 1 to N - 1 do
    begin
      if Tokens[I].Kind = stkSymbol then
      begin
        if Tokens[I].Value = '(' then
          Inc(Depth)
        else if (Tokens[I].Value = ')') and (Depth > 0) then
          Dec(Depth);
      end
      else if (Depth = 0) and (Tokens[I].Kind = stkWord) then
      begin
        TokUpper := Tokens[I].UpperValue;
        if (TokUpper = 'SELECT') or (TokUpper = 'INSERT') or
           (TokUpper = 'UPDATE') or (TokUpper = 'DELETE') then
        begin
          Verb := TokUpper;
          VerbIdx := I;
          Break;
        end;
      end;
    end;
    if Verb = '' then
      Exit;
  end;

  // 1. Perintah destruktif langsung: DROP / TRUNCATE
  if (Verb = 'DROP') or (Verb = 'TRUNCATE') then
  begin
    Result.RiskLevel := srDangerDestructive;
    Result.MatchedKeyword := Verb;
    Result.Reason := Format('Perintah destruktif %s terdeteksi.', [Verb]);
    Exit;
  end;

  // 2. Perintah ALTER destruktif (mis. ALTER TABLE ... DROP COLUMN/CONSTRAINT)
  if Verb = 'ALTER' then
  begin
    Depth := 0;
    for I := VerbIdx + 1 to N - 1 do
    begin
      if Tokens[I].Kind = stkSymbol then
      begin
        if Tokens[I].Value = '(' then
          Inc(Depth)
        else if (Tokens[I].Value = ')') and (Depth > 0) then
          Dec(Depth);
      end
      else if (Depth = 0) and (Tokens[I].Kind = stkWord) and (Tokens[I].UpperValue = 'DROP') then
      begin
        Result.RiskLevel := srDangerDestructive;
        Result.MatchedKeyword := 'ALTER ... DROP';
        Result.Reason := 'Perintah destruktif ALTER ... DROP terdeteksi.';
        Exit;
      end;
    end;
    Exit;
  end;

  // 3. Perintah modifikasi massal tanpa klausa WHERE: UPDATE / DELETE
  if (Verb = 'UPDATE') or (Verb = 'DELETE') then
  begin
    Depth := 0;
    HasWhere := False;
    for I := VerbIdx + 1 to N - 1 do
    begin
      if Tokens[I].Kind = stkSymbol then
      begin
        if Tokens[I].Value = '(' then
          Inc(Depth)
        else if (Tokens[I].Value = ')') and (Depth > 0) then
          Dec(Depth);
      end
      else if (Depth = 0) and (Tokens[I].Kind = stkWord) and (Tokens[I].UpperValue = 'WHERE') then
      begin
        HasWhere := True;
        Break;
      end;
    end;

    if not HasWhere then
    begin
      Result.RiskLevel := srWarnNoWhere;
      Result.MatchedKeyword := Verb;
      Result.Reason := Format('Perintah %s tanpa klausa WHERE terdeteksi.', [Verb]);
    end;
  end;
end;

class function TSafetyGuard.AnalyzeSql(const ASql: string;
  AEngine: TDbEngineType): TSafetyCheckResult;
var
  Stmts: TStringArray;
  I: SizeInt;
  CurRes: TSafetyCheckResult;
begin
  Result := Default(TSafetyCheckResult);
  Result.RiskLevel := srNone;

  if Trim(ASql) = '' then
    Exit;

  Stmts := TSqlTokenizer.SplitStatements(ASql, AEngine);
  for I := 0 to High(Stmts) do
  begin
    CurRes := AnalyzeSingleStatement(Stmts[I], AEngine);
    if RiskPriority(CurRes.RiskLevel) > RiskPriority(Result.RiskLevel) then
    begin
      Result := CurRes;
      // Risiko tertinggi sudah ditemukan; hentikan pemindaian lebih awal
      if Result.RiskLevel = srDangerDestructive then
        Break;
    end;
  end;
end;

class function TSafetyGuard.CheckExecutionSafety(const ASql: string;
  const AProfile: TConnProfile): TSafetyCheckResult;
begin
  Result := Default(TSafetyCheckResult);
  Result.RiskLevel := srNone;

  // Proteksi ketat hanya diberlakukan pada koneksi bertanda PRODUCTION
  if AProfile.EnvType <> envProduction then
    Exit;

  Result := AnalyzeSql(ASql, AProfile.Engine);

  case Result.RiskLevel of
    srWarnNoWhere:
      begin
        if not AppConfig.Safety.WarnProductionWithoutWhere then
          Result.RiskLevel := srNone
        else
          Result.RequiresDbNameConfirmation := False;
      end;
    srDangerDestructive:
      begin
        Result.RequiresDbNameConfirmation := AppConfig.Safety.RequireDbNameOnProdDrop;
      end;
  end;
end;

class function TSafetyGuard.GetConfirmationTargetName(
  const AProfile: TConnProfile): string; inline;
begin
  if Trim(AProfile.Database) <> '' then
    Result := Trim(AProfile.Database)
  else
    Result := Trim(AProfile.Name);
end;

class function TSafetyGuard.VerifyConfirmationInput(
  const AProfile: TConnProfile; const AUserInput: string): Boolean; inline;
var
  Expected: string;
begin
  Expected := GetConfirmationTargetName(AProfile);
  Result := (Expected <> '') and SameText(Trim(AUserInput), Expected);
end;

end.

