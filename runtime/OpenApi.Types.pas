{$IFDEF FPC}{$MODE DELPHIUNICODE}{$H+}{$ENDIF}
{$Q-}{$R-}
unit OpenApi.Types;

{ Shared helpers: scalar array types, ISO 8601 and invariant float formatting. }

interface

uses
  SysUtils;

type
  TInt64Array = array of Int64;
  TDoubleArray = array of Double;
  TBooleanArray = array of Boolean;

{ Parses an ISO 8601 / RFC 3339 date or date-time into a TDateTime in UTC.
  Accepts 'YYYY-MM-DD' (midnight UTC), 'YYYY-MM-DDThh:mm[:ss[.fff...]]' followed
  by 'Z' or an offset ('+hh:mm', '+hhmm', '+hh'); no zone means UTC.
  Digits beyond milliseconds are truncated. Raises EConvertError. }
function ParseIso8601(const S: string): TDateTime;
function TryParseIso8601(const S: string; out Value: TDateTime): Boolean;

{ Formats a UTC TDateTime as 'YYYY-MM-DDThh:mm:ssZ', or with '.fff' when the
  value has a non-zero millisecond part. }
function FormatIso8601(Value: TDateTime): string;

{ Invariant float helpers: always '.' as decimal separator, independent of the
  global FormatSettings. FormatDoubleInvariant gives the shortest form that reads
  back exactly (positional for 1E-6 <= |x| < 1E21, otherwise 'd.dddE+n'). }
function InvariantFormatSettings: TFormatSettings;
function FormatDoubleInvariant(Value: Double): string;
function TryStrToDoubleInvariant(const S: string; out Value: Double): Boolean;
function StrToDoubleInvariant(const S: string): Double;

{ Current UTC time. }
function UtcNow: TDateTime;

implementation

uses
{$IFDEF MSWINDOWS}
  Windows,
{$ENDIF}
{$IFDEF FPC}
  DateUtils,
{$ENDIF}
  Math, Classes;

function InvariantFormatSettings: TFormatSettings;
begin
  FillChar(Result, SizeOf(Result), 0);
  Result.DecimalSeparator := '.';
  Result.ThousandSeparator := ',';
  Result.DateSeparator := '-';
  Result.TimeSeparator := ':';
  Result.ListSeparator := ',';
end;

{$IFDEF FPC}
{ FloatToStrF caps the precision at 15 digits on targets where Extended is a
  Double, which does not round-trip. Build the shortest round-trip form from the
  17 significant digits that Str produces instead. }
function FormatDoubleInvariant(Value: Double): string;
var
  FS: TFormatSettings;
  Raw: ShortString;
  S, Mant, Digits, Cand, ExpStr: string;
  Neg: Boolean;
  Exp10, P, I, K, E: Integer;
  Back: Double;
  D: array[0..17] of Integer;

  function Build(const Dg: string; Ex: Integer): string;
  var
    Z: Integer;
  begin
    if (Ex >= 21) or (Ex < -6) then
    begin
      Result := Dg[1];
      if Length(Dg) > 1 then
        Result := Result + '.' + Copy(Dg, 2, MaxInt);
      if Ex < 0 then
        Result := Result + 'E-' + IntToStr(-Ex)
      else
        Result := Result + 'E+' + IntToStr(Ex);
    end
    else if Ex >= 0 then
    begin
      if Length(Dg) <= Ex + 1 then
      begin
        Result := Dg;
        for Z := 1 to Ex + 1 - Length(Dg) do
          Result := Result + '0';
      end
      else
        Result := Copy(Dg, 1, Ex + 1) + '.' + Copy(Dg, Ex + 2, MaxInt);
    end
    else
    begin
      Result := '0.';
      for Z := 1 to -Ex - 1 do
        Result := Result + '0';
      Result := Result + Dg;
    end;
  end;

begin
  if IsNaN(Value) then
  begin
    Result := 'NaN';
    Exit;
  end;
  if IsInfinite(Value) then
  begin
    if Value < 0 then Result := '-Infinity' else Result := 'Infinity';
    Exit;
  end;
  FS := InvariantFormatSettings;
  Str(Value:30, Raw);
  S := Trim(string(Raw));
  Neg := (S <> '') and (S[1] = '-');
  if Neg then
    Delete(S, 1, 1);
  K := Pos('E', S);
  Mant := Copy(S, 1, K - 1);
  Exp10 := StrToInt(Copy(S, K + 1, MaxInt));
  Digits := '';
  for I := 1 to Length(Mant) do
    if Mant[I] <> '.' then
      Digits := Digits + Mant[I];
  while Length(Digits) < 17 do
    Digits := Digits + '0';
  if Value = 0 then
  begin
    Result := '0';
    Exit;
  end;
  for P := 1 to 17 do
  begin
    for I := 0 to 16 do
      D[I] := Ord(Digits[I + 1]) - Ord('0');
    E := Exp10;
    if P < 17 then
    begin
      if D[P] >= 5 then
      begin
        I := P - 1;
        while (I >= 0) and (D[I] = 9) do
        begin
          D[I] := 0;
          Dec(I);
        end;
        if I < 0 then
        begin
          D[0] := 1;
          Inc(E);
        end
        else
          Inc(D[I]);
      end;
    end;
    Cand := '';
    for I := 0 to P - 1 do
      Cand := Cand + Chr(Ord('0') + D[I]);
    while (Length(Cand) > 1) and (Cand[Length(Cand)] = '0') do
      Delete(Cand, Length(Cand), 1);
    if E < 0 then ExpStr := 'E-' + IntToStr(-E) else ExpStr := 'E+' + IntToStr(E);
    if TryStrToFloat(Cand[1] + '.' + Copy(Cand, 2, MaxInt) + '0' + ExpStr, Back, FS) and
      (Abs(Back) = Abs(Value)) then
      Break;
  end;
  Result := Build(Cand, E);
  if Neg then
    Result := '-' + Result;
end;
{$ELSE}
function FormatDoubleInvariant(Value: Double): string;
var
  FS: TFormatSettings;
  Back: Double;
begin
  FS := InvariantFormatSettings;
  Result := FloatToStrF(Value, ffGeneral, 15, 0, FS);
  if not TryStrToFloat(Result, Back, FS) or (Back <> Value) then
    Result := FloatToStrF(Value, ffGeneral, 17, 0, FS);
end;
{$ENDIF}

function TryStrToDoubleInvariant(const S: string; out Value: Double): Boolean;
var
  FS: TFormatSettings;
begin
  FS := InvariantFormatSettings;
  Result := TryStrToFloat(S, Value, FS);
end;

function StrToDoubleInvariant(const S: string): Double;
begin
  if not TryStrToDoubleInvariant(S, Result) then
    raise EConvertError.Create('Invalid number: ' + S);
end;

function UtcNow: TDateTime;
{$IFDEF MSWINDOWS}
var
  ST: TSystemTime;
begin
  GetSystemTime(ST);
  Result := SystemTimeToDateTime(ST);
end;
{$ELSE}
{$IFDEF FPC}
begin
  Result := LocalTimeToUniversal(Now);
end;
{$ELSE}
begin
  Result := Now;
end;
{$ENDIF}
{$ENDIF}

function TryParseIso8601(const S: string; out Value: TDateTime): Boolean;
var
  P, L: Integer;

  function ReadDigits(Count: Integer; out N: Integer): Boolean;
  var
    I: Integer;
  begin
    Result := False;
    N := 0;
    if P + Count - 1 > L then
      Exit;
    for I := 0 to Count - 1 do
    begin
      if (S[P + I] < '0') or (S[P + I] > '9') then
        Exit;
      N := N * 10 + (Ord(S[P + I]) - Ord('0'));
    end;
    Inc(P, Count);
    Result := True;
  end;

var
  Y, Mo, D, H, Mi, Sec, Ms, OffH, OffM, N, Digits: Integer;
  DatePart, TimePart: TDateTime;
  Sign: Integer;
  Frac: Integer;
begin
  Result := False;
  Value := 0;
  L := Length(S);
  P := 1;
  H := 0; Mi := 0; Sec := 0; Ms := 0; OffH := 0; OffM := 0; Sign := 1;

  if not ReadDigits(4, Y) then Exit;
  if (P > L) or (S[P] <> '-') then Exit;
  Inc(P);
  if not ReadDigits(2, Mo) then Exit;
  if (P > L) or (S[P] <> '-') then Exit;
  Inc(P);
  if not ReadDigits(2, D) then Exit;
  if not TryEncodeDate(Y, Mo, D, DatePart) then Exit;

  if P > L then
  begin
    Value := DatePart;
    Result := True;
    Exit;
  end;

  if not ((S[P] = 'T') or (S[P] = 't') or (S[P] = ' ')) then Exit;
  Inc(P);
  if not ReadDigits(2, H) then Exit;
  if (P > L) or (S[P] <> ':') then Exit;
  Inc(P);
  if not ReadDigits(2, Mi) then Exit;
  if (P <= L) and (S[P] = ':') then
  begin
    Inc(P);
    if not ReadDigits(2, Sec) then Exit;
    if (P <= L) and ((S[P] = '.') or (S[P] = ',')) then
    begin
      Inc(P);
      Digits := 0;
      Frac := 0;
      while (P <= L) and (S[P] >= '0') and (S[P] <= '9') do
      begin
        if Digits < 3 then
          Frac := Frac * 10 + (Ord(S[P]) - Ord('0'));
        Inc(Digits);
        Inc(P);
      end;
      if Digits = 0 then Exit;
      while Digits < 3 do
      begin
        Frac := Frac * 10;
        Inc(Digits);
      end;
      Ms := Frac;
    end;
  end;
  if not TryEncodeTime(H, Mi, Sec, Ms, TimePart) then Exit;

  if P <= L then
  begin
    if (S[P] = 'Z') or (S[P] = 'z') then
      Inc(P)
    else if (S[P] = '+') or (S[P] = '-') then
    begin
      if S[P] = '-' then Sign := -1;
      Inc(P);
      if not ReadDigits(2, OffH) then Exit;
      if (P <= L) and (S[P] = ':') then
        Inc(P);
      if P <= L then
        if not ReadDigits(2, OffM) then Exit;
      if (OffH > 23) or (OffM > 59) then Exit;
    end
    else
      Exit;
  end;
  if P <= L then Exit;

  N := Sign * (OffH * 60 + OffM);
  Value := DatePart + TimePart - N / 1440.0;
  Result := True;
end;

function ParseIso8601(const S: string): TDateTime;
begin
  if not TryParseIso8601(S, Result) then
    raise EConvertError.Create('Invalid ISO 8601 date/time: ' + S);
end;

function FormatIso8601(Value: TDateTime): string;
var
  Y, Mo, D, H, Mi, Sec, Ms: Word;
begin
  DecodeDate(Value, Y, Mo, D);
  DecodeTime(Value, H, Mi, Sec, Ms);
  Result := Format('%.4d-%.2d-%.2dT%.2d:%.2d:%.2d', [Y, Mo, D, H, Mi, Sec]);
  if Ms <> 0 then
    Result := Result + Format('.%.3d', [Ms]);
  Result := Result + 'Z';
end;

end.
