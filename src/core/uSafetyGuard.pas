unit uSafetyGuard;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, uDbTypes, uAppConfig, uSqlTokenizer;

type
  // =========================================================================
  // PELINDUNG EKSEKUSI SQL PRODUKSI (PURE FPC, ZERO LCL)
  // Mendeteksi perintah destruktif (DROP/TRUNCATE/RENAME/ALTER DROP),
  // perubahan struktur tabel (Visual Table Designer), UPDATE/DELETE tanpa
  // klausa WHERE, serta memvalidasi klausa filter/sort server-side
  // =========================================================================
  TSafetyGuard = class
  private
    class function AnalyzeSingleStatement(const AStmt: string;
      AEngine: TDbEngineType): TSafetyCheckResult;
    class function RiskPriority(ARisk: TSafetyRiskLevel): Integer; inline;
    class function ExtractLeadingVerb(const ATokens: TSqlTokenArray;
      out AVerbIdx: SizeInt): string;
  public
    // Analisis murni terhadap SQL tanpa mempertimbangkan lingkungan koneksi
    class function AnalyzeSql(const ASql: string;
      AEngine: TDbEngineType): TSafetyCheckResult;

    // Evaluasi keamanan lengkap berdasarkan profil koneksi & pengaturan AppConfig
    class function CheckExecutionSafety(const ASql: string;
      const AProfile: TConnProfile): TSafetyCheckResult;

    // Alias inline untuk konsistensi pemanggilan dari layer GUI
    class function EvaluateSql(const AProfile: TConnProfile;
      const ASql: string): TSafetyCheckResult; inline;

    // Evaluasi khusus DDL dari Visual Table Designer (CREATE/ALTER/DROP/RENAME)
    class function CheckDdlSafety(const ADdlSql: string;
      const AProfile: TConnProfile): TSafetyCheckResult;

    // Memeriksa apakah SQL melakukan mutasi data atau struktur (DML/DDL)
    class function IsMutatingSql(const ASql: string;
      AEngine: TDbEngineType): Boolean;

    // Validasi klausa WHERE / ORDER BY pada filter server-side & preset tabel
    // Mencegah multi-statement injection dan keyword mutasi di level teratas
    class function ValidateFilterClause(const AClause: string;
      AEngine: TDbEngineType; out AReason: string): Boolean;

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

class function TSafetyGuard.ExtractLeadingVerb(const ATokens: TSqlTokenArray;
  out AVerbIdx: SizeInt): string;
var
  I, N, Depth: SizeInt;
  Verb, TokUpper: string;
begin
  Result := '';
  AVerbIdx := -1;
  N := Length(ATokens);
  if (N = 0) or (ATokens[0].Kind <> stkWord) then
    Exit;

  AVerbIdx := 0;
  Verb := ATokens[0].UpperValue;

  // Tangani CTE (WITH ... SELECT/INSERT/UPDATE/DELETE ...) dengan melompati blok kurung
  if Verb = 'WITH' then
  begin
    Depth := 0;
    for I := 1 to N - 1 do
    begin
      if ATokens[I].Kind = stkSymbol then
      begin
        if ATokens[I].Value = '(' then
          Inc(Depth)
        else if (ATokens[I].Value = ')') and (Depth > 0) then
          Dec(Depth);
      end
      else if (Depth = 0) and (ATokens[I].Kind = stkWord) then
      begin
        TokUpper := ATokens[I].UpperValue;
        if (TokUpper = 'SELECT') or (TokUpper = 'INSERT') or
           (TokUpper = 'UPDATE') or (TokUpper = 'DELETE') or
           (TokUpper = 'REPLACE') then
        begin
          AVerbIdx := I;
          Exit(TokUpper);
        end;
      end;
    end;
    AVerbIdx := -1;
    Exit('');
  end;

  Result := Verb;
end;

class function TSafetyGuard.AnalyzeSingleStatement(const AStmt: string;
  AEngine: TDbEngineType): TSafetyCheckResult;
var
  Tokens: TSqlTokenArray;
  I, N, Depth, VerbIdx: SizeInt;
  Verb, TokUpper: string;
  HasWhere, HasRiskyAlter: Boolean;
  RiskyAlterKw: string;
begin
  Result := Default(TSafetyCheckResult);
  Result.RiskLevel := srNone;

  Tokens := TSqlTokenizer.Tokenize(AStmt, True, AEngine);
  N := Length(Tokens);
  if N = 0 then
    Exit;

  Verb := ExtractLeadingVerb(Tokens, VerbIdx);
  if Verb = '' then
    Exit;

  // 1. Perintah destruktif langsung: DROP / TRUNCATE / RENAME
  if (Verb = 'DROP') or (Verb = 'TRUNCATE') or (Verb = 'RENAME') then
  begin
    Result.RiskLevel := srDangerDestructive;
    Result.MatchedKeyword := Verb;
    Result.Reason := Format('Perintah destruktif %s terdeteksi.', [Verb]);
    Exit;
  end;

  // 2. Perintah ALTER: DROP bersifat destruktif; MODIFY/CHANGE/RENAME/ALTER bersifat peringatan
  if Verb = 'ALTER' then
  begin
    Depth := 0;
    HasRiskyAlter := False;
    RiskyAlterKw := '';

    for I := VerbIdx + 1 to N - 1 do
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
        if TokUpper = 'DROP' then
        begin
          Result.RiskLevel := srDangerDestructive;
          Result.MatchedKeyword := 'ALTER ... DROP';
          Result.Reason := 'Perintah destruktif ALTER ... DROP terdeteksi.';
          Exit;
        end
        else if (not HasRiskyAlter) and
                ((TokUpper = 'MODIFY') or (TokUpper = 'CHANGE') or
                 (TokUpper = 'RENAME') or (TokUpper = 'ALTER')) then
        begin
          HasRiskyAlter := True;
          RiskyAlterKw := 'ALTER ... ' + TokUpper;
        end;
      end;
    end;

    if HasRiskyAlter then
    begin
      Result.RiskLevel := srWarnNoWhere;
      Result.MatchedKeyword := RiskyAlterKw;
      Result.Reason := Format('Perubahan struktur tabel (%s) berpotensi memengaruhi data.', [RiskyAlterKw]);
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

class function TSafetyGuard.EvaluateSql(const AProfile: TConnProfile;
  const ASql: string): TSafetyCheckResult; inline;
begin
  Result := CheckExecutionSafety(ASql, AProfile);
end;

class function TSafetyGuard.CheckDdlSafety(const ADdlSql: string;
  const AProfile: TConnProfile): TSafetyCheckResult;
begin
  Result := CheckExecutionSafety(ADdlSql, AProfile);

  // Pada koneksi PRODUCTION, perubahan skema (mis. ALTER ADD COLUMN / CREATE TABLE)
  // dari Visual Table Designer tetap menampilkan konfirmasi peringatan minimal
  if (AProfile.EnvType = envProduction) and (Result.RiskLevel = srNone) and
     (Trim(ADdlSql) <> '') then
  begin
    Result.RiskLevel := srWarnNoWhere;
    Result.MatchedKeyword := 'DDL';
    Result.Reason := 'Perubahan struktur tabel (DDL) pada database PRODUCTION memerlukan konfirmasi.';
    Result.RequiresDbNameConfirmation := False;
  end;
end;

class function TSafetyGuard.IsMutatingSql(const ASql: string;
  AEngine: TDbEngineType): Boolean;
var
  Stmts: TStringArray;
  Tokens: TSqlTokenArray;
  I, VerbIdx: SizeInt;
  Verb: string;
begin
  Result := False;
  if Trim(ASql) = '' then
    Exit;

  Stmts := TSqlTokenizer.SplitStatements(ASql, AEngine);
  for I := 0 to High(Stmts) do
  begin
    Tokens := TSqlTokenizer.Tokenize(Stmts[I], True, AEngine);
    Verb := ExtractLeadingVerb(Tokens, VerbIdx);
    if (Verb = 'INSERT') or (Verb = 'UPDATE') or (Verb = 'DELETE') or
       (Verb = 'REPLACE') or (Verb = 'MERGE') or (Verb = 'CREATE') or
       (Verb = 'ALTER') or (Verb = 'DROP') or (Verb = 'TRUNCATE') or
       (Verb = 'RENAME') or (Verb = 'GRANT') or (Verb = 'REVOKE') then
      Exit(True);
  end;
end;

class function TSafetyGuard.ValidateFilterClause(const AClause: string;
  AEngine: TDbEngineType; out AReason: string): Boolean;
var
  CleanClause, TokUpper: string;
  Stmts: TStringArray;
  Tokens: TSqlTokenArray;
  I, Depth: SizeInt;
begin
  Result := True;
  AReason := '';
  CleanClause := Trim(AClause);
  if CleanClause = '' then
    Exit;

  Stmts := TSqlTokenizer.SplitStatements(CleanClause, AEngine);
  if Length(Stmts) > 1 then
  begin
    AReason := 'Klausa filter/sort tidak boleh mengandung lebih dari satu statement SQL.';
    Exit(False);
  end;

  Tokens := TSqlTokenizer.Tokenize(CleanClause, True, AEngine);
  Depth := 0;
  for I := 0 to High(Tokens) do
  begin
    if Tokens[I].Kind = stkSymbol then
    begin
      if Tokens[I].Value = ';' then
      begin
        AReason := 'Karakter titik koma (;) tidak diizinkan pada klausa filter/sort.';
        Exit(False);
      end
      else if Tokens[I].Value = '(' then
        Inc(Depth)
      else if (Tokens[I].Value = ')') and (Depth > 0) then
        Dec(Depth);
    end
    else if (Depth = 0) and (Tokens[I].Kind = stkWord) then
    begin
      TokUpper := Tokens[I].UpperValue;
      if (TokUpper = 'DROP') or (TokUpper = 'DELETE') or (TokUpper = 'UPDATE') or
         (TokUpper = 'INSERT') or (TokUpper = 'ALTER') or (TokUpper = 'TRUNCATE') or
         (TokUpper = 'CREATE') or (TokUpper = 'RENAME') or (TokUpper = 'EXEC') or
         (TokUpper = 'EXECUTE') or (TokUpper = 'GRANT') or (TokUpper = 'REVOKE') or
         (TokUpper = 'ATTACH') or (TokUpper = 'DETACH') or (TokUpper = 'PRAGMA') then
      begin
        AReason := Format('Keyword "%s" tidak diizinkan pada klausa filter/sort.', [TokUpper]);
        Exit(False);
      end;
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
