unit uSqlTokenizer;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, uDbTypes;

type
  // =========================================================================
  // 1. JENIS TOKEN & STRUKTUR HASIL LEXER SQL
  // =========================================================================
  TSqlTokenKind = (
    stkUnknown,
    stkWord,          // Keyword atau identifier tanpa tanda kutip
    stkQuotedIdent,   // "ident", `ident`, atau [ident]
    stkString,        // 'string' atau $$dollar_quoted$$ (PostgreSQL)
    stkNumber,        // Integer / Float literal
    stkOperator,      // =, <>, !=, <=, >=, ::, ->, ->>, ||, dll.
    stkSymbol,        // (, ), ,, ., *, +, -, /
    stkSemicolon,     // ;
    stkLineComment,   // -- ... atau # ... (MySQL/MariaDB)
    stkBlockComment,  // /* ... */
    stkWhitespace
  );

  TSqlToken = record
    Kind: TSqlTokenKind;
    StartPos: SizeInt;   // Indeks 1-based pada string SQL asli
    Len: SizeInt;
    Line: Integer;
    Col: Integer;
    Value: string;
    UpperValue: string;  // Terisi otomatis khusus untuk stkWord (pencocokan cepat)
  end;
  TSqlTokenArray = array of TSqlToken;

  // Struktur pemetaan alias tabel untuk mendukung Auto-Complete editor SQL
  TSqlTableAlias = record
    TableName: string;
    AliasName: string;
  end;
  TSqlTableAliasArray = array of TSqlTableAlias;

  // =========================================================================
  // 2. LIGHTWEIGHT SQL LEXER & UTILITY (PURE FPC, POINTER-BASED WIN64)
  // =========================================================================
  TSqlTokenizer = class
  private
    class function IsSpace(C: AnsiChar): Boolean; inline;
    class function IsDigit(C: AnsiChar): Boolean; inline;
    class function IsIdentStart(C: AnsiChar): Boolean; inline;
    class function IsIdentPart(C: AnsiChar): Boolean; inline;
    class function StripIdentifierQuotes(const AIdent: string): string; inline;
    class function TryMatchDollarTag(P, EndP: PAnsiChar;
      out ATagLen: SizeInt): Boolean;
  public
    // Tokenisasi seluruh string SQL (ASkipTrivia = True melewati spasi & komentar)
    class function Tokenize(const ASql: string; ASkipTrivia: Boolean = True;
      AEngine: TDbEngineType = dePostgreSQL): TSqlTokenArray;

    // Memecah skrip multi-statement berdasarkan ';' di luar string/komentar/dollar-quote
    class function SplitStatements(const ASql: string;
      AEngine: TDbEngineType = dePostgreSQL): TStringArray;

    // Mengambil keyword pertama yang signifikan (SELECT, UPDATE, DELETE, DROP, dll.)
    class function GetFirstKeyword(const ASql: string;
      AEngine: TDbEngineType = dePostgreSQL): string;

    // Mengekstrak pasangan tabel & alias dari klausa FROM / JOIN
    class function ExtractTableAliases(const ASql: string;
      AEngine: TDbEngineType = dePostgreSQL): TSqlTableAliasArray;

    // Formatter SQL ringan (memperbesar keyword & merapikan baris klausa utama)
    class function FormatSqlBasic(const ASql: string;
      AUppercaseKeywords: Boolean = True;
      AEngine: TDbEngineType = dePostgreSQL): string;

    // Pengecekan keyword SQL standar (pencarian biner O(log n))
    class function IsSqlKeyword(const AUpperWord: string): Boolean;
  end;

implementation

const
  // Daftar keyword SQL terurut alfabetis (WAJIB urut untuk binary search)
  SQL_KEYWORDS: array[0..99] of string = (
    'ADD', 'ALL', 'ALTER', 'ANALYZE', 'AND', 'AS', 'ASC', 'BEGIN', 'BETWEEN',
    'BY', 'CASCADE', 'CASE', 'CAST', 'CHECK', 'COLLATE', 'COLUMN', 'COMMIT',
    'CONFLICT', 'CONSTRAINT', 'CREATE', 'CROSS', 'CURRENT_DATE', 'CURRENT_TIME',
    'CURRENT_TIMESTAMP', 'DATABASE', 'DEFAULT', 'DELETE', 'DESC', 'DISTINCT',
    'DO', 'DROP', 'ELSE', 'END', 'EXCEPT', 'EXISTS', 'EXPLAIN', 'FALSE',
    'FETCH', 'FOREIGN', 'FROM', 'FULL', 'FUNCTION', 'GRANT', 'GROUP', 'HAVING',
    'IF', 'ILIKE', 'IN', 'INDEX', 'INNER', 'INSERT', 'INTERSECT', 'INTO', 'IS',
    'JOIN', 'KEY', 'LEFT', 'LIKE', 'LIMIT', 'NOT', 'NULL', 'OFFSET', 'ON', 'OR',
    'ORDER', 'OUTER', 'OVER', 'PARTITION', 'PRAGMA', 'PRIMARY', 'PROCEDURE',
    'REFERENCES', 'RELEASE', 'RENAME', 'REPLACE', 'RESTRICT', 'RETURNING',
    'REVOKE', 'RIGHT', 'ROLLBACK', 'SAVEPOINT', 'SCHEMA', 'SELECT', 'SET',
    'SHOW', 'TABLE', 'TEMPORARY', 'THEN', 'TRIGGER', 'TRUE', 'TRUNCATE',
    'UNION', 'UNIQUE', 'UPDATE', 'USING', 'VALUES', 'VIEW', 'WHEN', 'WHERE',
    'WITH'
  );

  // Klausa utama yang diberi baris baru pada FormatSqlBasic
  NEWLINE_CLAUSES: array[0..11] of string = (
    'FROM', 'WHERE', 'JOIN', 'LEFT', 'RIGHT', 'INNER', 'OUTER', 'CROSS',
    'GROUP', 'ORDER', 'HAVING', 'LIMIT'
  );

{ TSqlTokenizer }

class function TSqlTokenizer.IsSpace(C: AnsiChar): Boolean; inline;
begin
  Result := C in [' ', #9, #10, #13, #11, #12];
end;

class function TSqlTokenizer.IsDigit(C: AnsiChar): Boolean; inline;
begin
  Result := C in ['0'..'9'];
end;

class function TSqlTokenizer.IsIdentStart(C: AnsiChar): Boolean; inline;
begin
  Result := (C in ['A'..'Z', 'a'..'z', '_']) or (Ord(C) >= 128);
end;

class function TSqlTokenizer.IsIdentPart(C: AnsiChar): Boolean; inline;
begin
  Result := (C in ['A'..'Z', 'a'..'z', '0'..'9', '_', '$']) or (Ord(C) >= 128);
end;

class function TSqlTokenizer.StripIdentifierQuotes(const AIdent: string): string; inline;
var
  L: SizeInt;
begin
  L := Length(AIdent);
  if (L >= 2) and (
    ((AIdent[1] = '"') and (AIdent[L] = '"')) or
    ((AIdent[1] = '`') and (AIdent[L] = '`')) or
    ((AIdent[1] = '[') and (AIdent[L] = ']'))
  ) then
    Result := Copy(AIdent, 2, L - 2)
  else
    Result := AIdent;
end;

class function TSqlTokenizer.TryMatchDollarTag(P, EndP: PAnsiChar;
  out ATagLen: SizeInt): Boolean;
var
  Cur: PAnsiChar;
begin
  Result := False;
  ATagLen := 0;
  if (P >= EndP) or (P^ <> '$') then
    Exit;

  Cur := P + 1;
  // Bentuk pendek: $$
  if (Cur < EndP) and (Cur^ = '$') then
  begin
    ATagLen := 2;
    Exit(True);
  end;

  // Bentuk bertag: $tag$ (karakter pertama harus huruf/underscore)
  if (Cur < EndP) and IsIdentStart(Cur^) then
  begin
    Inc(Cur);
    while (Cur < EndP) and (Cur^ in ['A'..'Z', 'a'..'z', '0'..'9', '_']) do
      Inc(Cur);
    if (Cur < EndP) and (Cur^ = '$') then
    begin
      ATagLen := (Cur - P) + 1;
      Exit(True);
    end;
  end;
end;

class function TSqlTokenizer.IsSqlKeyword(const AUpperWord: string): Boolean;
var
  Lo, Hi, Mid, Cmp: Integer;
begin
  Lo := Low(SQL_KEYWORDS);
  Hi := High(SQL_KEYWORDS);
  while Lo <= Hi do
  begin
    Mid := (Lo + Hi) shr 1;
    Cmp := CompareStr(SQL_KEYWORDS[Mid], AUpperWord);
    if Cmp = 0 then
      Exit(True)
    else if Cmp < 0 then
      Lo := Mid + 1
    else
      Hi := Mid - 1;
  end;
  Result := False;
end;

class function TSqlTokenizer.Tokenize(const ASql: string; ASkipTrivia: Boolean;
  AEngine: TDbEngineType): TSqlTokenArray;
var
  BaseP, P, EndP, TokStart: PAnsiChar;
  Line, Col, TokLine, TokCol: Integer;
  Count, Cap: SizeInt;
  TokKind: TSqlTokenKind;
  TagLen, NestLevel: SizeInt;
  QuoteCh: AnsiChar;
  AllowBackslashEscape, AllowHashComment, AllowNestedBlock: Boolean;

  procedure PushToken(AKind: TSqlTokenKind; AStart: PAnsiChar; ALen: SizeInt;
    ALine, ACol: Integer);
  var
    ValStr: string;
  begin
    if ASkipTrivia and (AKind in [stkWhitespace, stkLineComment, stkBlockComment]) then
      Exit;

    if Count >= Cap then
    begin
      if Cap = 0 then
        Cap := 64
      else
        Cap := Cap * 2;
      SetLength(Result, Cap);
    end;

    SetString(ValStr, AStart, ALen);
    Result[Count].Kind := AKind;
    Result[Count].StartPos := (AStart - BaseP) + 1;
    Result[Count].Len := ALen;
    Result[Count].Line := ALine;
    Result[Count].Col := ACol;
    Result[Count].Value := ValStr;
    if AKind = stkWord then
      Result[Count].UpperValue := UpperCase(ValStr)
    else
      Result[Count].UpperValue := '';
    Inc(Count);
  end;

  procedure AdvanceOne; inline;
  begin
    if P^ = #10 then
    begin
      Inc(Line);
      Col := 1;
    end
    else
      Inc(Col);
    Inc(P);
  end;

begin
  Result := nil;
  if ASql = '' then
    Exit;

  AllowBackslashEscape := AEngine in [deMySQL, deMariaDB];
  AllowHashComment     := AEngine in [deMySQL, deMariaDB];
  AllowNestedBlock     := (AEngine = dePostgreSQL);

  BaseP := PAnsiChar(ASql);
  P := BaseP;
  EndP := BaseP + Length(ASql);
  Line := 1;
  Col := 1;
  Count := 0;
  Cap := 0;

  while P < EndP do
  begin
    TokStart := P;
    TokLine := Line;
    TokCol := Col;

    // 1. Whitespace
    if IsSpace(P^) then
    begin
      while (P < EndP) and IsSpace(P^) do
        AdvanceOne;
      PushToken(stkWhitespace, TokStart, P - TokStart, TokLine, TokCol);
      Continue;
    end;

    // 2. Line Comment: -- ...
    if (P^ = '-') and ((P + 1) < EndP) and ((P + 1)^ = '-') then
    begin
      AdvanceOne;
      AdvanceOne;
      while (P < EndP) and (P^ <> #10) and (P^ <> #13) do
        AdvanceOne;
      PushToken(stkLineComment, TokStart, P - TokStart, TokLine, TokCol);
      Continue;
    end;

    // 3. Line Comment khusus MySQL/MariaDB: # ...
    if AllowHashComment and (P^ = '#') then
    begin
      AdvanceOne;
      while (P < EndP) and (P^ <> #10) and (P^ <> #13) do
        AdvanceOne;
      PushToken(stkLineComment, TokStart, P - TokStart, TokLine, TokCol);
      Continue;
    end;

    // 4. Block Comment: /* ... */ (mendukung nested comment di PostgreSQL)
    if (P^ = '/') and ((P + 1) < EndP) and ((P + 1)^ = '*') then
    begin
      AdvanceOne;
      AdvanceOne;
      NestLevel := 1;
      while (P < EndP) and (NestLevel > 0) do
      begin
        if AllowNestedBlock and (P^ = '/') and ((P + 1) < EndP) and ((P + 1)^ = '*') then
        begin
          Inc(NestLevel);
          AdvanceOne;
          AdvanceOne;
        end
        else if (P^ = '*') and ((P + 1) < EndP) and ((P + 1)^ = '/') then
        begin
          Dec(NestLevel);
          AdvanceOne;
          AdvanceOne;
        end
        else
          AdvanceOne;
      end;
      PushToken(stkBlockComment, TokStart, P - TokStart, TokLine, TokCol);
      Continue;
    end;

    // 5. String Literal: '...'
    if P^ = '''' then
    begin
      AdvanceOne;
      while P < EndP do
      begin
        if AllowBackslashEscape and (P^ = '\') and ((P + 1) < EndP) then
        begin
          AdvanceOne;
          AdvanceOne;
        end
        else if P^ = '''' then
        begin
          AdvanceOne;
          // Escaped quote ''
          if (P < EndP) and (P^ = '''') then
            AdvanceOne
          else
            Break;
        end
        else
          AdvanceOne;
      end;
      PushToken(stkString, TokStart, P - TokStart, TokLine, TokCol);
      Continue;
    end;

    // 6. Dollar-Quoted String khusus PostgreSQL: $$...$$ atau $tag$...$tag$
    if (AEngine = dePostgreSQL) and (P^ = '$') and TryMatchDollarTag(P, EndP, TagLen) then
    begin
      // Lewati tag pembuka
      while TagLen > 0 do
      begin
        AdvanceOne;
        Dec(TagLen);
      end;
      // Hitung ulang panjang tag pembuka dari TokStart
      TagLen := P - TokStart;
      while P < EndP do
      begin
        if (P^ = '$') and ((EndP - P) >= TagLen) and (CompareByte(TokStart^, P^, TagLen) = 0) then
        begin
          while TagLen > 0 do
          begin
            AdvanceOne;
            Dec(TagLen);
          end;
          Break;
        end;
        AdvanceOne;
      end;
      PushToken(stkString, TokStart, P - TokStart, TokLine, TokCol);
      Continue;
    end;

    // 7. Quoted Identifier: "...", `...`, atau [...]
    if P^ in ['"', '`', '['] then
    begin
      if P^ = '[' then
        QuoteCh := ']'
      else
        QuoteCh := P^;
      AdvanceOne;
      while P < EndP do
      begin
        if P^ = QuoteCh then
        begin
          AdvanceOne;
          if (QuoteCh <> ']') and (P < EndP) and (P^ = QuoteCh) then
            AdvanceOne
          else
            Break;
        end
        else
          AdvanceOne;
      end;
      PushToken(stkQuotedIdent, TokStart, P - TokStart, TokLine, TokCol);
      Continue;
    end;

    // 8. Angka (Integer / Float / Scientific)
    if IsDigit(P^) then
    begin
      while (P < EndP) and IsDigit(P^) do
        AdvanceOne;
      if (P < EndP) and (P^ = '.') and ((P + 1) < EndP) and IsDigit((P + 1)^) then
      begin
        AdvanceOne;
        while (P < EndP) and IsDigit(P^) do
          AdvanceOne;
      end;
      if (P < EndP) and (P^ in ['e', 'E']) then
      begin
        AdvanceOne;
        if (P < EndP) and (P^ in ['+', '-']) then
          AdvanceOne;
        while (P < EndP) and IsDigit(P^) do
          AdvanceOne;
      end;
      PushToken(stkNumber, TokStart, P - TokStart, TokLine, TokCol);
      Continue;
    end;

    // 9. Keyword atau Identifier
    if IsIdentStart(P^) then
    begin
      AdvanceOne;
      while (P < EndP) and IsIdentPart(P^) do
        AdvanceOne;
      PushToken(stkWord, TokStart, P - TokStart, TokLine, TokCol);
      Continue;
    end;

    // 10. Semicolon (pemisah statement)
    if P^ = ';' then
    begin
      AdvanceOne;
      PushToken(stkSemicolon, TokStart, 1, TokLine, TokCol);
      Continue;
    end;

    // 11. Operator multi-karakter umum (<=, >=, <>, !=, ::, ||, ->, ->>, :=)
    if (P^ in ['<', '>', '!', ':', '|', '-']) and ((P + 1) < EndP) then
    begin
      if ((P^ = '-') and ((P + 1)^ = '>') and ((P + 2) < EndP) and ((P + 2)^ = '>')) then
      begin
        AdvanceOne; AdvanceOne; AdvanceOne;
        PushToken(stkOperator, TokStart, 3, TokLine, TokCol);
        Continue;
      end;

      if ((P^ = '<') and ((P + 1)^ in ['=', '>'])) or
         ((P^ = '>') and ((P + 1)^ = '=')) or
         ((P^ = '!') and ((P + 1)^ = '=')) or
         ((P^ = ':') and ((P + 1)^ in [':', '='])) or
         ((P^ = '|') and ((P + 1)^ = '|')) or
         ((P^ = '-') and ((P + 1)^ = '>')) then
      begin
        AdvanceOne; AdvanceOne;
        PushToken(stkOperator, TokStart, 2, TokLine, TokCol);
        Continue;
      end;
    end;

    // 12. Operator tunggal & simbol lainnya
    if P^ in ['=', '<', '>'] then
      TokKind := stkOperator
    else if P^ in ['(', ')', ',', '.', '*', '+', '-', '/', '%', '@', '?'] then
      TokKind := stkSymbol
    else
      TokKind := stkUnknown;

    AdvanceOne;
    PushToken(TokKind, TokStart, 1, TokLine, TokCol);
  end;

  SetLength(Result, Count);
end;

class function TSqlTokenizer.SplitStatements(const ASql: string;
  AEngine: TDbEngineType): TStringArray;
var
  Tokens: TSqlTokenArray;
  I, StmtCount, Cap: SizeInt;
  SegStart, SegEnd: SizeInt;
  Part: string;

  procedure AddStatement(const S: string);
  var
    Trimmed: string;
  begin
    Trimmed := Trim(S);
    if Trimmed = '' then
      Exit;
    if StmtCount >= Cap then
    begin
      if Cap = 0 then Cap := 8 else Cap := Cap * 2;
      SetLength(Result, Cap);
    end;
    Result[StmtCount] := Trimmed;
    Inc(StmtCount);
  end;

begin
  Result := nil;
  if Trim(ASql) = '' then
    Exit;

  Tokens := Tokenize(ASql, True, AEngine);
  if Length(Tokens) = 0 then
    Exit;

  StmtCount := 0;
  Cap := 0;
  SegStart := 1;

  for I := 0 to High(Tokens) do
  begin
    if Tokens[I].Kind = stkSemicolon then
    begin
      SegEnd := Tokens[I].StartPos - 1;
      if SegEnd >= SegStart then
      begin
        Part := Copy(ASql, SegStart, SegEnd - SegStart + 1);
        AddStatement(Part);
      end;
      SegStart := Tokens[I].StartPos + Tokens[I].Len;
    end;
  end;

  if SegStart <= Length(ASql) then
  begin
    Part := Copy(ASql, SegStart, Length(ASql) - SegStart + 1);
    AddStatement(Part);
  end;

  SetLength(Result, StmtCount);
end;

class function TSqlTokenizer.GetFirstKeyword(const ASql: string;
  AEngine: TDbEngineType): string;
var
  Tokens: TSqlTokenArray;
  I: SizeInt;
begin
  Result := '';
  Tokens := Tokenize(ASql, True, AEngine);
  for I := 0 to High(Tokens) do
  begin
    if Tokens[I].Kind = stkWord then
      Exit(Tokens[I].UpperValue);
  end;
end;

class function TSqlTokenizer.ExtractTableAliases(const ASql: string;
  AEngine: TDbEngineType): TSqlTableAliasArray;
var
  Tokens: TSqlTokenArray;
  I, N, Count, Cap: SizeInt;
  TblName, AliasName: string;
begin
  Result := nil;
  Tokens := Tokenize(ASql, True, AEngine);
  N := Length(Tokens);
  if N < 2 then
    Exit;

  Count := 0;
  Cap := 0;
  I := 0;

  while I < N do
  begin
    if (Tokens[I].Kind = stkWord) and
       ((Tokens[I].UpperValue = 'FROM') or (Tokens[I].UpperValue = 'JOIN')) then
    begin
      Inc(I);
      if (I >= N) or not (Tokens[I].Kind in [stkWord, stkQuotedIdent]) then
        Continue;

      TblName := StripIdentifierQuotes(Tokens[I].Value);
      Inc(I);

      // Tangani format schema.table
      if (I + 1 < N) and (Tokens[I].Kind = stkSymbol) and (Tokens[I].Value = '.') and
         (Tokens[I + 1].Kind in [stkWord, stkQuotedIdent]) then
      begin
        TblName := StripIdentifierQuotes(Tokens[I + 1].Value);
        Inc(I, 2);
      end;

      AliasName := '';
      if I < N then
      begin
        if (Tokens[I].Kind = stkWord) and (Tokens[I].UpperValue = 'AS') then
        begin
          Inc(I);
          if (I < N) and (Tokens[I].Kind in [stkWord, stkQuotedIdent]) then
          begin
            AliasName := StripIdentifierQuotes(Tokens[I].Value);
            Inc(I);
          end;
        end
        else if (Tokens[I].Kind = stkQuotedIdent) or
                ((Tokens[I].Kind = stkWord) and (not IsSqlKeyword(Tokens[I].UpperValue))) then
        begin
          AliasName := StripIdentifierQuotes(Tokens[I].Value);
          Inc(I);
        end;
      end;

      if TblName <> '' then
      begin
        if AliasName = '' then
          AliasName := TblName;

        if Count >= Cap then
        begin
          if Cap = 0 then Cap := 8 else Cap := Cap * 2;
          SetLength(Result, Cap);
        end;
        Result[Count].TableName := TblName;
        Result[Count].AliasName := AliasName;
        Inc(Count);
      end;
      Continue;
    end;
    Inc(I);
  end;

  SetLength(Result, Count);
end;

class function TSqlTokenizer.FormatSqlBasic(const ASql: string;
  AUppercaseKeywords: Boolean; AEngine: TDbEngineType): string;
var
  Tokens: TSqlTokenArray;
  I, J: SizeInt;
  OutBuf, TokText, UpperTok: string;
  NeedNewLine, PrevNoSpace, CurNoSpace: Boolean;

  function IsNewLineClause(const U: string): Boolean;
  var
    K: Integer;
  begin
    for K := Low(NEWLINE_CLAUSES) to High(NEWLINE_CLAUSES) do
      if NEWLINE_CLAUSES[K] = U then
        Exit(True);
    Result := False;
  end;

begin
  Result := Trim(ASql);
  if Result = '' then
    Exit;

  Tokens := Tokenize(ASql, False, AEngine);
  if Length(Tokens) = 0 then
    Exit;

  OutBuf := '';
  PrevNoSpace := True;

  for I := 0 to High(Tokens) do
  begin
    if Tokens[I].Kind = stkWhitespace then
      Continue;

    if (Tokens[I].Kind = stkWord) and AUppercaseKeywords and IsSqlKeyword(Tokens[I].UpperValue) then
      TokText := Tokens[I].UpperValue
    else
      TokText := Tokens[I].Value;

    UpperTok := Tokens[I].UpperValue;
    NeedNewLine := (Tokens[I].Kind = stkWord) and (OutBuf <> '') and IsNewLineClause(UpperTok);

    // Hindari memecah "LEFT JOIN" / "INNER JOIN" / "ORDER BY" menjadi dua baris
    if NeedNewLine and (UpperTok = 'JOIN') then
    begin
      J := I - 1;
      while (J >= 0) and (Tokens[J].Kind = stkWhitespace) do
        Dec(J);
      if (J >= 0) and (Tokens[J].Kind = stkWord) and
         ((Tokens[J].UpperValue = 'LEFT') or (Tokens[J].UpperValue = 'RIGHT') or
          (Tokens[J].UpperValue = 'INNER') or (Tokens[J].UpperValue = 'OUTER') or
          (Tokens[J].UpperValue = 'CROSS') or (Tokens[J].UpperValue = 'FULL')) then
        NeedNewLine := False;
    end;

    CurNoSpace := (Tokens[I].Kind = stkSemicolon) or
                  ((Tokens[I].Kind = stkSymbol) and ((TokText = ',') or (TokText = '.') or (TokText = ')')));

    if NeedNewLine then
      OutBuf := OutBuf + LineEnding + TokText
    else if (not PrevNoSpace) and (not CurNoSpace) then
      OutBuf := OutBuf + ' ' + TokText
    else
      OutBuf := OutBuf + TokText;

    if Tokens[I].Kind = stkSemicolon then
    begin
      OutBuf := OutBuf + LineEnding;
      PrevNoSpace := True;
    end
    else
      PrevNoSpace := (Tokens[I].Kind = stkSymbol) and ((TokText = '(') or (TokText = '.'));
  end;

  Result := Trim(OutBuf);
end;

end.

