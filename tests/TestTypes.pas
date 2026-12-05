{$IFDEF FPC}{$MODE DELPHIUNICODE}{$H+}{$ENDIF}
unit TestTypes;

interface

procedure RunTypesTests;

implementation

uses
  SysUtils, DateUtils, OpenApi.Types, TestHarness;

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

procedure TestInvariantFloats;
var
  V: Double;
begin
  CheckEqualStr('1.5', FormatDoubleInvariant(1.5), '1.5');
  CheckEqualStr('0.1', FormatDoubleInvariant(0.1), '0.1');
  CheckEqualStr('-3', FormatDoubleInvariant(-3.0), 'integer value');
  V := 1;
  V := V / 3;
  Check(StrToDoubleInvariant(FormatDoubleInvariant(V)) = V, 'one third round trip');
  CheckEqualStr('0.3333333333333333', FormatDoubleInvariant(V), 'one third shortest form');
  V := 2;
  V := V / 3;
  Check(StrToDoubleInvariant(FormatDoubleInvariant(V)) = V, 'two thirds round trip');
  V := 9007199254740993.0;
  Check(StrToDoubleInvariant(FormatDoubleInvariant(V)) = V, '2^53 + 1 round trip');
  V := 1.7976931348623157E308;
  Check(StrToDoubleInvariant(FormatDoubleInvariant(V)) = V, 'max double round trip');
  V := 5E-324;
  Check(StrToDoubleInvariant(FormatDoubleInvariant(V)) = V, 'min denormal round trip');
  V := 0.1;
  V := V + 0.2;
  Check(StrToDoubleInvariant(FormatDoubleInvariant(V)) = V, '0.1 + 0.2 round trip');
  CheckEqualStr('0.30000000000000004', FormatDoubleInvariant(V), '0.1 + 0.2 shortest form');
  Check(StrToDoubleInvariant(FormatDoubleInvariant(1E300)) = 1E300, 'large round trip');
  Check(StrToDoubleInvariant(FormatDoubleInvariant(1E-300)) = 1E-300, 'small round trip');
  CheckEqualFloat(1234.5, StrToDoubleInvariant('1234.5'), 'parse with a dot');
  Check(not TryStrToDoubleInvariant('1,5', V) or (V <> 1.5), 'comma is not a decimal separator');
  Check(not TryStrToDoubleInvariant('abc', V), 'garbage rejected');
end;

procedure TestArrayTypes;
var
  I: TInt64Array;
  D: TDoubleArray;
  B: TBooleanArray;
begin
  SetLength(I, 2); I[1] := 9000000000;
  SetLength(D, 1); D[0] := 0.5;
  SetLength(B, 1); B[0] := True;
  CheckEqualInt(9000000000, I[1], 'int64 array');
  CheckEqualFloat(0.5, D[0], 'double array');
  Check(B[0], 'boolean array');
end;

procedure RunTypesTests;
begin
  RunTest('iso8601 parse', TestParseIso8601);
  RunTest('iso8601 errors', TestParseIso8601Errors);
  RunTest('iso8601 format', TestFormatIso8601);
  RunTest('invariant floats', TestInvariantFloats);
  RunTest('array types', TestArrayTypes);
end;

end.
