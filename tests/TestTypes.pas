{$IFDEF FPC}{$MODE DELPHIUNICODE}{$H+}{$ENDIF}
unit TestTypes;

interface

procedure RunTypesTests;

implementation

uses
  SysUtils, DateUtils, Math, OpenApi.Types, TestHarness;

function Utc(Y, Mo, D, H, Mi, S, Ms: Word): TDateTime;
begin
  Result := EncodeDate(Y, Mo, D) + EncodeTime(H, Mi, S, Ms);
end;

procedure CheckParse(const Text: string; Expected: TDateTime);
var
  Actual: TDateTime;
begin
  Actual := ParseIso8601(Text);
  // compare to the millisecond
  CheckEqualInt(0, Round((Actual - Expected) * 86400000.0), 'parse ' + Text);
end;

procedure TestParseIso8601;
begin
  CheckParse('2024-03-05T10:20:30Z', Utc(2024, 3, 5, 10, 20, 30, 0));
  CheckParse('2024-03-05T10:20:30z', Utc(2024, 3, 5, 10, 20, 30, 0));
  CheckParse('2024-03-05T10:20:30', Utc(2024, 3, 5, 10, 20, 30, 0));
  CheckParse('2024-03-05T10:20Z', Utc(2024, 3, 5, 10, 20, 0, 0));
  CheckParse('2024-03-05 10:20:30Z', Utc(2024, 3, 5, 10, 20, 30, 0));
  CheckParse('2024-03-05', Utc(2024, 3, 5, 0, 0, 0, 0));
  CheckParse('2024-03-05T10:20:30.5Z', Utc(2024, 3, 5, 10, 20, 30, 500));
  CheckParse('2024-03-05T10:20:30.123Z', Utc(2024, 3, 5, 10, 20, 30, 123));
  CheckParse('2024-03-05T10:20:30.123456789Z', Utc(2024, 3, 5, 10, 20, 30, 123));
  CheckParse('2024-03-05T10:20:30+02:00', Utc(2024, 3, 5, 8, 20, 30, 0));
  CheckParse('2024-03-05T10:20:30-05:30', Utc(2024, 3, 5, 15, 50, 30, 0));
  CheckParse('2024-03-05T10:20:30+0200', Utc(2024, 3, 5, 8, 20, 30, 0));
  CheckParse('2024-03-05T10:20:30+02', Utc(2024, 3, 5, 8, 20, 30, 0));
  CheckParse('2024-03-05T01:00:00.250+02:00', Utc(2024, 3, 4, 23, 0, 0, 250));
  CheckParse('2024-12-31T23:30:00-01:00', Utc(2025, 1, 1, 0, 30, 0, 0));
  CheckParse('2024-02-29T00:00:00Z', Utc(2024, 2, 29, 0, 0, 0, 0));
end;

function ParseBad(const Text: string): Boolean;
var
  D: TDateTime;
begin
  Result := not TryParseIso8601(Text, D);
end;

procedure TestParseIso8601Errors;
begin
  Check(ParseBad(''), 'empty');
  Check(ParseBad('2024'), 'year only');
  Check(ParseBad('2024-03'), 'year-month');
  Check(ParseBad('2024-13-01'), 'month 13');
  Check(ParseBad('2023-02-29'), 'not a leap year');
  Check(ParseBad('2024-03-05T25:00:00Z'), 'hour 25');
  Check(ParseBad('2024-03-05T10:61:00Z'), 'minute 61');
  Check(ParseBad('2024-03-05T10:20:30.Z'), 'empty fraction');
  Check(ParseBad('2024-03-05T10:20:30X'), 'bad zone');
  Check(ParseBad('2024-03-05T10:20:30Zjunk'), 'trailing junk');
  Check(ParseBad('2024-03-05T10:20:30+2'), 'one digit offset');
  Check(ParseBad('2024-03-05T10:20:30+01:'), 'offset with a colon and nothing after it');
  Check(ParseBad('2024-03-05T10:20:30+01:5'), 'offset with a one digit minute');
  Check(ParseBad('2024-03-05T10:20:61Z'), 'second 61');
  Check(ParseBad('2024-03-05T'), 'missing time');
  Check(ParseBad('2024/03/05'), 'wrong separators');
  Check(ParseBad('10:20:30'), 'time only');
  try
    ParseIso8601('nope');
    Check(False, 'ParseIso8601 must raise');
  except
    on EConvertError do Check(True, 'ParseIso8601 raises EConvertError');
  end;
end;

procedure TestOffsetsAndLeapSecond;
begin
  CheckParse('2024-03-05T10:20:30+01:30', Utc(2024, 3, 5, 8, 50, 30, 0));
  CheckParse('2024-03-05T10:20:30-0130', Utc(2024, 3, 5, 11, 50, 30, 0));
  CheckParse('2024-03-05T10:20:30+01', Utc(2024, 3, 5, 9, 20, 30, 0));
  // leap second: clamped to the last millisecond of the minute
  CheckParse('2016-12-31T23:59:60Z', Utc(2016, 12, 31, 23, 59, 59, 999));
  CheckParse('2016-12-31T23:59:60.5Z', Utc(2016, 12, 31, 23, 59, 59, 999));
  CheckParse('2016-12-31T23:59:60+00:00', Utc(2016, 12, 31, 23, 59, 59, 999));
end;

procedure TestUtcNow;
var
  D: Double;
begin
  D := Abs(UtcNow - Now);
  Check(D < 1.0, 'UtcNow is within a day of the local clock');
end;

procedure TestFormatIso8601;
begin
  CheckEqualStr('2024-03-05T10:20:30Z', FormatIso8601(Utc(2024, 3, 5, 10, 20, 30, 0)), 'plain');
  CheckEqualStr('2024-03-05T10:20:30.045Z', FormatIso8601(Utc(2024, 3, 5, 10, 20, 30, 45)), 'milliseconds');
  CheckEqualStr('2024-03-05T00:00:00Z', FormatIso8601(Utc(2024, 3, 5, 0, 0, 0, 0)), 'midnight');
  CheckEqualStr('0999-01-02T00:00:00Z', FormatIso8601(EncodeDate(999, 1, 2)), 'year padded');
  CheckEqualStr('2025-01-01T00:30:00Z',
    FormatIso8601(ParseIso8601('2024-12-31T23:30:00-01:00')), 'offset normalised to UTC');
  CheckEqualStr('2024-03-05T10:20:30.500Z',
    FormatIso8601(ParseIso8601('2024-03-05T10:20:30.5Z')), 'parse then format');
end;

{ Exact doubles are built with the C runtime, not with Pascal literals: the
  compiler's own literal reader is not correctly rounded on every target. }
function Dbl(const S: string): Double;
begin
  Result := StrToDoubleInvariant(S);
end;

procedure CheckShortest(const Text, Msg: string);
var
  V: Double;
begin
  V := Dbl(Text);
  CheckEqualStr(Text, FormatDoubleInvariant(V), Msg + ' written');
  Check(Dbl(FormatDoubleInvariant(V)) = V, Msg + ' round trip');
end;

procedure TestInvariantFloats;
var
  V: Double;
begin
  CheckEqualStr('1.5', FormatDoubleInvariant(1.5), '1.5');
  CheckEqualStr('0.1', FormatDoubleInvariant(Dbl('0.1')), '0.1');
  CheckEqualStr('-3', FormatDoubleInvariant(-3.0), 'integer value');
  V := 1;
  V := V / 3;
  Check(Dbl(FormatDoubleInvariant(V)) = V, 'one third round trip');
  CheckEqualStr('0.3333333333333333', FormatDoubleInvariant(V), 'one third shortest form');
  V := 2;
  V := V / 3;
  Check(Dbl(FormatDoubleInvariant(V)) = V, 'two thirds round trip');
  V := Dbl('9007199254740993');
  Check(Dbl(FormatDoubleInvariant(V)) = V, '2^53 + 1 round trip');
  V := Dbl('1.7976931348623157E308');
  Check(Dbl(FormatDoubleInvariant(V)) = V, 'max double round trip');
  CheckEqualStr('1.7976931348623157E+308', FormatDoubleInvariant(V), 'max double text');
  V := Dbl('5E-324');
  Check(Dbl(FormatDoubleInvariant(V)) = V, 'min denormal round trip');
  CheckEqualStr('5E-324', FormatDoubleInvariant(V), 'min denormal text');
  V := Dbl('0.1') + Dbl('0.2');
  Check(Dbl(FormatDoubleInvariant(V)) = V, '0.1 + 0.2 round trip');
  CheckEqualStr('0.30000000000000004', FormatDoubleInvariant(V), '0.1 + 0.2 shortest form');
  V := Dbl('1E300');
  Check(Dbl(FormatDoubleInvariant(V)) = V, 'large round trip');
  CheckEqualStr('1E+300', FormatDoubleInvariant(V), '1e300 text');
  V := Dbl('1E-300');
  Check(Dbl(FormatDoubleInvariant(V)) = V, 'small round trip');
  CheckEqualStr('1E-300', FormatDoubleInvariant(V), '1e-300 text');
  CheckEqualStr('123456789012345680', FormatDoubleInvariant(Dbl('123456789012345678')),
    '18 digit integer shortest form');
  Check(Dbl('123456789012345678') = Dbl('123456789012345680'), '18 digit integer parses to nearest double');
  // common prices come back exactly as written
  CheckShortest('12.34', 'price 12.34');
  CheckShortest('9.99', 'price 9.99');
  CheckShortest('0.07', 'price 0.07');
  CheckShortest('1234567.89', 'price 1234567.89');
  // negative zero keeps its sign: '-0' (valid JSON, reads back as -0.0)
  V := -1;
  V := V * 0;
  CheckEqualStr('-0', FormatDoubleInvariant(V), 'negative zero');
  CheckEqualStr('0', FormatDoubleInvariant(0), 'positive zero');
  Check(Dbl('-0') = 0, '-0 parses');
  CheckEqualStr('NaN', FormatDoubleInvariant(NaN), 'NaN');
  CheckEqualStr('-Infinity', FormatDoubleInvariant(NegInfinity), '-Infinity');
  CheckEqualFloat(1234.5, Dbl('1234.5'), 'parse with a dot');
  CheckEqualFloat(0.0001, Dbl('0.1e-3'), 'parse exponent form');
  Check(not TryStrToDoubleInvariant('1,5', V), 'comma is not a decimal separator');
  Check(not TryStrToDoubleInvariant('abc', V), 'garbage rejected');
  Check(not TryStrToDoubleInvariant('', V), 'empty rejected');
  Check(not TryStrToDoubleInvariant('0x10', V), 'hex rejected');
  Check(not TryStrToDoubleInvariant('inf', V), 'inf rejected');
  Check(not TryStrToDoubleInvariant('nan', V), 'nan rejected');
  Check(not TryStrToDoubleInvariant('Infinity', V), 'Infinity rejected');
  Check(not TryStrToDoubleInvariant('+1', V), 'leading plus rejected');
  Check(not TryStrToDoubleInvariant('.5', V), 'bare fraction rejected');
  Check(not TryStrToDoubleInvariant('1.', V), 'trailing dot rejected');
  Check(not TryStrToDoubleInvariant('01', V), 'leading zero rejected');
  Check(not TryStrToDoubleInvariant(' 1', V), 'leading space rejected');
  Check(not TryStrToDoubleInvariant('1e', V), 'empty exponent rejected');
  Check(not TryStrToDoubleInvariant('1e999', V), 'overflow rejected');
  Check(TryStrToDoubleInvariant('1e-999', V) and (V = 0), 'underflow reads as zero');
end;

procedure TestIsoDate;
var
  D: TDate;
begin
  Check(TryParseIsoDate('2026-02-28', D), 'plain date parses');
  CheckEqualStr('2026-02-28', FormatIsoDate(D), 'date round trip');
  Check(Frac(D) = 0, 'date is midnight');
  Check(TryParseIsoDate('0001-01-01', D) and (FormatIsoDate(D) = '0001-01-01'), 'first day');
  Check(not TryParseIsoDate('2026-02-30', D), 'February 30 rejected');
  Check(D = 0, 'failed parse gives 0');
  Check(not TryParseIsoDate('2026-02-28T00:00:00Z', D), 'date-time is not a date');
  Check(not TryParseIsoDate('2026-2-28', D), 'unpadded month rejected');
  Check(not TryParseIsoDate('20260228', D), 'basic format rejected');
  Check(not TryParseIsoDate('', D), 'empty rejected');
  CheckEqualStr('2026-12-31', FormatIsoDate(ParseIso8601('2026-12-31T23:59:59.999Z')), 'format drops the time');
end;

procedure TestTextToInt;
begin
  Check(TextToInt64('-9000000000') = -9000000000, 'int64 text');
  Check(TextToInt('42') = 42, 'int text');
  Check(TextToIntDef('x', -1) = -1, 'default on junk');
  Check(TextToIntDef('', 7) = 7, 'default on empty');
  Check(TextToIntDef('08', -1) = 8, 'leading zero');
end;

procedure TestScalarText;
var
  V: TArray<string>;
begin
  CheckEqualStr('-9000000000', Int64ToText(-9000000000), 'int64');
  CheckEqualStr('true', BooleanToText(True), 'true');
  CheckEqualStr('false', BooleanToText(False), 'false');
  CheckEqualStr('0.5', DoubleToText(0.5), 'double');
  V := nil;
  CheckEqualStr('', JoinValues(V, ','), 'empty array joins to nothing');
  SetLength(V, 3);
  V[0] := 'a'; V[1] := 'b'; V[2] := 'c';
  CheckEqualStr('a,b,c', JoinValues(V, ','), 'joined');
  SetLength(V, 1);
  CheckEqualStr('a', JoinValues(V, ', '), 'single item has no separator');
end;

procedure TestErrorText;
begin
  try
    raise EConvertError.Create(ErrorText('caf' + #$00E9));
  except
    on E: EConvertError do
      CheckEqualStr('caf', Copy(ErrorMessage(E), 1, 3), 'message text survives');
  end;
end;

procedure RunTypesTests;
begin
  RunTest('iso8601 parse', TestParseIso8601);
  RunTest('iso8601 errors', TestParseIso8601Errors);
  RunTest('iso8601 offsets and leap second', TestOffsetsAndLeapSecond);
  RunTest('utc now', TestUtcNow);
  RunTest('iso8601 format', TestFormatIso8601);
  RunTest('invariant floats', TestInvariantFloats);
  RunTest('iso date', TestIsoDate);
  RunTest('scalar text', TestScalarText);
  RunTest('text to integer', TestTextToInt);
  RunTest('error text', TestErrorText);
end;

end.
