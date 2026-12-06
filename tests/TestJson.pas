{$IFDEF FPC}{$MODE DELPHIUNICODE}{$H+}{$ENDIF}
unit TestJson;

interface

procedure RunJsonTests;

implementation

uses
  SysUtils, OpenApi.Json, OpenApi.Types, TestHarness;

const
  // non-ASCII characters are built from code points so the sources stay ASCII
  Emoji = #$D83D#$DE00;     // U+1F600
  EAcute = #$00E9;
  Euro = #$20AC;

function RoundTrip(const Text: string): string;
var
  N: TJsonNode;
begin
  N := TJsonNode.Parse(Text);
  try
    Result := N.ToJson;
  finally
    N.Free;
  end;
end;

function ParseFails(const Text: string): Boolean;
var
  N: TJsonNode;
begin
  Result := False;
  try
    N := TJsonNode.Parse(Text);
    N.Free;
  except
    on EJsonError do
      Result := True;
  end;
end;

procedure TestScalars;
var
  N: TJsonNode;
begin
  N := TJsonNode.Parse('  null ');
  Check(N.IsNull and (N.Kind = jkNull), 'null');
  N.Free;
  N := TJsonNode.Parse('true');
  Check(N.AsBoolean, 'true');
  N.Free;
  N := TJsonNode.Parse('false');
  Check(not N.AsBoolean, 'false');
  N.Free;
  N := TJsonNode.Parse('"a b"');
  CheckEqualStr('a b', N.AsString, 'string');
  N.Free;
  N := TJsonNode.Parse('-12');
  CheckEqualInt(-12, N.AsInt64, 'int');
  N.Free;
  N := TJsonNode.Parse('9223372036854775807');
  CheckEqualInt(High(Int64), N.AsInt64, 'max int64');
  N.Free;
end;

procedure TestNumbersKeepText;
var
  N: TJsonNode;
begin
  N := TJsonNode.Parse('[1.50, 1E+2, -0, 0.1e-3, 12345678901234567890]');
  try
    CheckEqualStr('1.50', N.Items(0).NumberText, 'text 1.50');
    CheckEqualStr('1E+2', N.Items(1).NumberText, 'text 1E+2');
    CheckEqualStr('-0', N.Items(2).NumberText, 'text -0');
    CheckEqualFloat(1.5, N.Items(0).AsDouble, 'double 1.50');
    CheckEqualFloat(100, N.Items(1).AsDouble, 'double 1E+2');
    CheckEqualFloat(0.0001, N.Items(3).AsDouble, 'double 0.1e-3');
    CheckEqualStr('[1.50,1E+2,-0,0.1e-3,12345678901234567890]', N.ToJson, 'round trip keeps text');
  finally
    N.Free;
  end;
end;

procedure TestNumberErrors;
var
  N: TJsonNode;
begin
  N := TJsonNode.Parse('[1.5, 12345678901234567890]');
  try
    Check(not False, 'parsed');
    try
      N.Items(0).AsInt64;
      Check(False, 'AsInt64 on 1.5 must raise');
    except
      on EJsonError do Check(True, 'AsInt64 on 1.5 raises');
    end;
    try
      N.Items(1).AsInt64;
      Check(False, 'AsInt64 overflow must raise');
    except
      on EJsonError do Check(True, 'AsInt64 overflow raises');
    end;
  finally
    N.Free;
  end;
end;

procedure TestInvalidNumbers;
begin
  Check(ParseFails('01'), 'leading zero');
  Check(ParseFails('-01'), 'negative leading zero');
  Check(ParseFails('1.'), 'trailing dot');
  Check(ParseFails('.5'), 'leading dot');
  Check(ParseFails('+1'), 'plus sign');
  Check(ParseFails('1e'), 'empty exponent');
  Check(ParseFails('-'), 'lone minus');
  Check(ParseFails('0x10'), 'hex');
  Check(ParseFails('NaN'), 'NaN');
  Check(ParseFails('Infinity'), 'Infinity');
  Check(not ParseFails('0'), 'zero ok');
  Check(not ParseFails('-0.0e+0'), 'exp form ok');
end;

procedure TestStructureErrors;
begin
  Check(ParseFails(''), 'empty');
  Check(ParseFails('   '), 'blank');
  Check(ParseFails('[1,]'), 'trailing comma array');
  Check(ParseFails('{"a":1,}'), 'trailing comma object');
  Check(ParseFails('[1 2]'), 'missing comma');
  Check(ParseFails('{"a" 1}'), 'missing colon');
  Check(ParseFails('{a:1}'), 'unquoted key');
  Check(ParseFails('{''a'':1}'), 'single quotes');
  Check(ParseFails('[1'), 'unterminated array');
  Check(ParseFails('{"a":1'), 'unterminated object');
  Check(ParseFails('"abc'), 'unterminated string');
  Check(ParseFails('1 2'), 'trailing data');
  Check(ParseFails('[] x'), 'trailing garbage');
  Check(ParseFails('tru'), 'truncated literal');
  Check(ParseFails('True'), 'capitalised literal');
  Check(ParseFails('// c'#10'1'), 'comment');
end;

procedure TestStringErrors;
begin
  Check(ParseFails('"a' + #9 + 'b"'), 'raw tab in string');
  Check(ParseFails('"a' + #10 + 'b"'), 'raw newline in string');
  Check(ParseFails('"a' + #0 + 'b"'), 'raw NUL in string');
  Check(ParseFails('"\x41"'), 'bad escape');
  Check(ParseFails('"\u12"'), 'short unicode escape');
  Check(ParseFails('"\u12G4"'), 'bad hex digit');
  Check(ParseFails('"\ud83d"'), 'lone high surrogate');
  Check(ParseFails('"\ude00"'), 'lone low surrogate');
  Check(ParseFails('"\ud83dA"'), 'high surrogate then non-low');
  Check(ParseFails('"\'), 'dangling backslash');
end;

procedure TestEscapes;
var
  N: TJsonNode;
begin
  N := TJsonNode.Parse('"q\"b\\s\/\b\f\n\r\tA\u00e9\u20ac"');
  try
    CheckEqualStr('q"b\s/'#8#12#10#13#9'A' + EAcute + Euro, N.AsString, 'escape decoding');
  finally
    N.Free;
  end;
end;

procedure TestSurrogatePairs;
var
  N: TJsonNode;
  S: string;
begin
  N := TJsonNode.Parse('"\ud83d\ude00"');
  try
    S := N.AsString;
    CheckEqualInt(2, Length(S), 'pair is two UTF-16 units');
    CheckEqualInt($D83D, Ord(S[1]), 'high unit');
    CheckEqualInt($DE00, Ord(S[2]), 'low unit');
    // written back as the character itself, not escaped
    CheckEqualStr('"' + Emoji + '"', N.ToJson, 'emoji written as UTF-8 character');
  finally
    N.Free;
  end;
  N := TJsonNode.Parse('"' + Emoji + '"');
  try
    CheckEqualStr(Emoji, N.AsString, 'literal emoji parses');
  finally
    N.Free;
  end;
end;

procedure TestSerialization;
var
  N: TJsonNode;
begin
  N := TJsonNode.NewString('a"b\c' + #1#31#10 + EAcute + Euro + Emoji + #$7F);
  try
    CheckEqualStr('"a\"b\\c\u0001\u001f\u000a' + EAcute + Euro + Emoji + #$7F + '"', N.ToJson,
      'only control chars, quote and backslash are escaped');
  finally
    N.Free;
  end;
  CheckEqualStr('{"a":[1,2,{"b":null}],"c":true}',
    RoundTrip(' { "a" : [ 1 , 2 , { "b" : null } ] , "c" : true } '), 'compact output');
  CheckEqualStr('[]', RoundTrip('[ ]'), 'empty array');
  CheckEqualStr('{}', RoundTrip('{ }'), 'empty object');
end;

procedure TestObjectOrderAndLookup;
var
  N: TJsonNode;
begin
  N := TJsonNode.Parse('{"z":1,"a":2,"M":3,"m":4}');
  try
    CheckEqualInt(4, N.Count, 'count');
    CheckEqualStr('z', N.Names(0), 'order 0');
    CheckEqualStr('a', N.Names(1), 'order 1');
    CheckEqualStr('M', N.Names(2), 'order 2');
    CheckEqualStr('m', N.Names(3), 'order 3');
    CheckEqualInt(3, N.Find('M').AsInt64, 'Find M');
    CheckEqualInt(4, N.Find('m').AsInt64, 'Find m (case-sensitive)');
    Check(N.Find('A') = nil, 'Find is case-sensitive');
    Check(N.Has('a') and not N.Has('b'), 'Has');
    CheckEqualStr('{"z":1,"a":2,"M":3,"m":4}', N.ToJson, 'insertion order output');
  finally
    N.Free;
  end;
end;

procedure TestBuilding;
var
  O, Arr: TJsonNode;
begin
  O := TJsonNode.NewObject;
  try
    O.Put('s', TJsonNode.NewString('x'));
    O.Put('i', TJsonNode.NewInt64(-5));
    O.Put('d', TJsonNode.NewDouble(1.5));
    O.Put('b', TJsonNode.NewBoolean(False));
    O.Put('n', TJsonNode.NewNull);
    Arr := O.Put('a', TJsonNode.NewArray);
    Arr.Add(TJsonNode.NewInt64(1));
    Arr.Add(TJsonNode.NewString('two'));
    O.Put('i', TJsonNode.NewInt64(7));   // replaces, keeps position
    CheckEqualStr('{"s":"x","i":7,"d":1.5,"b":false,"n":null,"a":[1,"two"]}', O.ToJson, 'built document');
    CheckEqualInt(6, O.Count, 'count after replace');
  finally
    O.Free;
  end;
end;

procedure TestDoubles;
var
  N: TJsonNode;
  Third: Double;
begin
  N := TJsonNode.NewDouble(StrToDoubleInvariant('0.1'));
  CheckEqualStr('0.1', N.NumberText, '0.1 uses a dot');
  N.Free;
  N := TJsonNode.NewDouble(StrToDoubleInvariant('-2.25'));
  CheckEqualStr('-2.25', N.ToJson, '-2.25');
  N.Free;
  Third := 1;
  Third := Third / 3;
  N := TJsonNode.NewDouble(Third);
  CheckEqualFloat(Third, N.AsDouble, 'one third reads back');
  Check(N.AsDouble = Third, 'one third exact');
  Check(Pos(',', N.NumberText) = 0, 'no comma');
  N.Free;
  N := TJsonNode.NewDouble(StrToDoubleInvariant('1E300'));
  Check(Pos('E', UpperCase(N.NumberText)) > 0, 'large value uses an exponent');
  Check(N.AsDouble = StrToDoubleInvariant('1E300'), '1e300 reads back');
  N.Free;
  N := TJsonNode.NewDouble(StrToDoubleInvariant('1E20'));
  CheckEqualStr('100000000000000000000', N.NumberText, '1e20 positional');
  N.Free;
  N := TJsonNode.NewDouble(StrToDoubleInvariant('0.000001'));
  CheckEqualStr('0.000001', N.NumberText, '1e-6 positional');
  N.Free;
  N := TJsonNode.NewDouble(StrToDoubleInvariant('1.5E-7'));
  CheckEqualStr('1.5E-7', N.NumberText, 'small value uses an exponent');
  N.Free;
  N := TJsonNode.NewDouble(StrToDoubleInvariant('123.456'));
  CheckEqualStr('123.456', N.NumberText, '123.456');
  N.Free;
  N := TJsonNode.NewDouble(0);
  CheckEqualStr('0', N.NumberText, 'zero');
  N.Free;
  N := TJsonNode.NewDouble(StrToDoubleInvariant('-0'));
  CheckEqualStr('-0', N.NumberText, 'negative zero keeps its sign');
  N.Free;
  N := TJsonNode.NewDouble(StrToDoubleInvariant('12.34'));
  CheckEqualStr('12.34', N.NumberText, 'price 12.34');
  N.Free;
  N := TJsonNode.NewDouble(StrToDoubleInvariant('9.99'));
  CheckEqualStr('9.99', N.NumberText, 'price 9.99');
  N.Free;
end;

procedure TestClone;
var
  N, C: TJsonNode;
begin
  N := TJsonNode.Parse('{"a":[1,{"b":"c"}],"d":1.50}');
  C := N.Clone;
  N.Free;
  try
    CheckEqualStr('{"a":[1,{"b":"c"}],"d":1.50}', C.ToJson, 'clone survives original');
  finally
    C.Free;
  end;
end;

procedure TestDepthLimit;
var
  Deep, Ok: string;
  I: Integer;
  N: TJsonNode;
  Msg: string;
begin
  Ok := '';
  for I := 1 to 512 do Ok := Ok + '[';
  for I := 1 to 512 do Ok := Ok + ']';
  N := TJsonNode.Parse(Ok);
  N.Free;
  Check(True, '512 levels parse');
  Deep := '[' + Ok + ']';
  Msg := '';
  try
    N := TJsonNode.Parse(Deep);
    N.Free;
  except
    on E: EJsonError do Msg := ErrorMessage(E);
  end;
  Check(Pos('nesting depth', Msg) > 0, '513 levels give a clear error: ' + Msg);
end;

procedure TestErrorPosition;
var
  Msg: string;
  N: TJsonNode;
begin
  Msg := '';
  try
    N := TJsonNode.Parse('{"a":' + #10 + '  tru}');
    N.Free;
  except
    on E: EJsonError do Msg := ErrorMessage(E);
  end;
  Check(Pos('line 2', Msg) > 0, 'message has the line: ' + Msg);
  Check(Pos('position', Msg) > 0, 'message has the position');
end;

procedure TestAccessorsRaise;
var
  N: TJsonNode;
begin
  N := TJsonNode.NewString('x');
  try
    try
      N.AsBoolean;
      Check(False, 'AsBoolean on string must raise');
    except
      on EJsonError do Check(True, 'AsBoolean on string raises');
    end;
    try
      N.Add(TJsonNode.NewNull);
      Check(False, 'Add on string must raise');
    except
      on EJsonError do Check(True, 'Add on string raises');
    end;
    CheckEqualInt(0, N.Count, 'scalar count is 0');
  finally
    N.Free;
  end;
end;

procedure TestUtf8Helpers;
var
  B: TBytes;
  S: string;
begin
  S := 'A' + EAcute + Euro + Emoji;
  B := StringToUtf8Bytes(S);
  CheckEqualInt(1 + 2 + 3 + 4, Length(B), 'byte length');
  CheckEqualInt($41, B[0], 'A');
  CheckEqualInt($C3, B[1], 'e acute lead');
  CheckEqualInt($A9, B[2], 'e acute trail');
  CheckEqualInt($E2, B[3], 'euro 1');
  CheckEqualInt($82, B[4], 'euro 2');
  CheckEqualInt($AC, B[5], 'euro 3');
  CheckEqualInt($F0, B[6], 'emoji 1');
  CheckEqualInt($9F, B[7], 'emoji 2');
  CheckEqualInt($98, B[8], 'emoji 3');
  CheckEqualInt($80, B[9], 'emoji 4');
  CheckEqualStr(S, Utf8BytesToString(B), 'round trip');
  CheckEqualInt(0, Length(StringToUtf8Bytes('')), 'empty');
  CheckEqualStr('', Utf8BytesToString(nil), 'empty decode');
  // U+10FFFF
  S := #$DBFF#$DFFF;
  B := StringToUtf8Bytes(S);
  CheckEqualInt(4, Length(B), 'max code point length');
  CheckEqualStr(S, Utf8BytesToString(B), 'max code point round trip');
end;

procedure TestUtf8Invalid;
var
  B: TBytes;
  S: string;
begin
  B := nil;
  SetLength(B, 3);
  B[0] := $41; B[1] := $FF; B[2] := $42;
  S := Utf8BytesToString(B);
  CheckEqualStr('A' + #$FFFD + 'B', S, 'invalid byte becomes U+FFFD');
  SetLength(B, 2);
  B[0] := $E2; B[1] := $82;   // truncated euro
  Check(Pos(#$FFFD, Utf8BytesToString(B)) > 0, 'truncated sequence becomes U+FFFD');
  SetLength(B, 2);
  B[0] := $C0; B[1] := $80;   // overlong NUL
  Check(Pos(#$FFFD, Utf8BytesToString(B)) > 0, 'overlong form rejected');
  SetLength(B, 3);
  B[0] := $ED; B[1] := $A0; B[2] := $80;  // encoded surrogate
  Check(Pos(#$FFFD, Utf8BytesToString(B)) > 0, 'encoded surrogate rejected');
  // lone surrogate in a string encodes as U+FFFD
  B := StringToUtf8Bytes(#$D83D);
  CheckEqualStr(#$FFFD, Utf8BytesToString(B), 'lone surrogate encodes as U+FFFD');
  // BOM skipped
  SetLength(B, 4);
  B[0] := $EF; B[1] := $BB; B[2] := $BF; B[3] := $41;
  CheckEqualStr('A', Utf8BytesToString(B), 'BOM skipped');
end;

procedure TestUnicodeDocumentRoundTrip;
var
  Src: string;
begin
  Src := '{"k' + EAcute + '":"' + Euro + Emoji + '"}';
  CheckEqualStr(Src, RoundTrip(Src), 'non-ASCII survives parse and ToJson');
  CheckEqualStr(Src, RoundTrip('{"k\u00e9":"\u20ac\ud83d\ude00"}'), 'escaped input is written as characters');
end;

procedure NewDoubleInf;
begin
  TJsonNode.NewDouble(1.0 / 0.0);
end;

procedure TestNonAnsiMemberNames;
const
  Doc = '{"na' + #$00EF + 've' + #$4E2D + '":1,"' + #$D83D#$DE00 + '":2,"' + #$20AC + '":"' + #$D83D#$DE00 + '"}';
var
  N, C: TJsonNode;
begin
  N := TJsonNode.Parse(Doc);
  try
    CheckEqualStr('na' + #$00EF + 've' + #$4E2D, N.Names(0), 'CJK member name kept');
    CheckEqualStr(#$D83D#$DE00, N.Names(1), 'emoji member name kept');
    CheckEqualStr(Doc, N.ToJson, 'round trip');
    Check(N.Has(#$D83D#$DE00), 'lookup by emoji name');
    Check(N.Find(#$20AC) <> nil, 'lookup by euro name');
    C := N.Clone;
    try
      CheckEqualStr(Doc, C.ToJson, 'clone round trip');
    finally
      C.Free;
    end;
    N.Put(#$4E2D#$6587, TJsonNode.NewInt64(3));
    N.Put(#$4E2D#$6590, TJsonNode.NewInt64(4));
    CheckEqualInt(5, N.Count, 'distinct CJK names do not collide');
  finally
    N.Free;
  end;
end;

procedure TestManyMembers;
var
  N: TJsonNode;
  I: Integer;
begin
  N := TJsonNode.NewObject;
  try
    for I := 0 to 99 do
      N.Put('k' + Int64ToText(I), TJsonNode.NewInt64(I));
    CheckEqualInt(100, N.Count, 'count');
    CheckEqualStr('k57', N.Names(57), 'name by index');
    CheckEqualInt(57, N.Find('k57').AsInt64, 'find');
    N.Put('k3', TJsonNode.NewInt64(-3));
    CheckEqualInt(100, N.Count, 'replace keeps count');
    CheckEqualInt(-3, N.Find('k3').AsInt64, 'replaced');
  finally
    N.Free;
  end;
end;

procedure AddToObject;
var
  N: TJsonNode;
begin
  N := TJsonNode.NewObject;
  try
    N.Add(TJsonNode.NewString('leaks unless freed by Add'));
  finally
    N.Free;
  end;
end;

procedure PutToArray;
var
  N: TJsonNode;
begin
  N := TJsonNode.NewArray;
  try
    N.Put('a', TJsonNode.NewString('leaks unless freed by Put'));
  finally
    N.Free;
  end;
end;

procedure TestOwnershipOnWrongKind;
begin
  // heaptrc (scripts/test.sh) reports a leak if the refused node is not freed
  CheckRaises(EJsonError, AddToObject, 'Add on an object raises');
  CheckRaises(EJsonError, PutToArray, 'Put on an array raises');
end;

procedure NewDoubleNaN;
begin
  TJsonNode.NewDouble(0.0 / 0.0);
end;

procedure TestNewDoubleRejectsNonFinite;
begin
  CheckRaises(EJsonError, NewDoubleNaN, 'NaN rejected');
  CheckRaises(EJsonError, NewDoubleInf, 'Infinity rejected');
end;

procedure TestStringArrayHelpers;
var
  A, B: TArray<string>;
  N: TJsonNode;
begin
  A := nil;
  SetLength(A, 3);
  A[0] := 'plain';
  A[1] := 'na' + #$00EF + 've' + #$4E2D;
  A[2] := #$D83D#$DE00;
  N := StringArrayToJson(A);
  try
    CheckEqualStr('["plain","na' + #$00EF + 've' + #$4E2D + '","' + #$D83D#$DE00 + '"]', N.ToJson, 'to json');
    B := JsonToStringArray(N);
    CheckEqualInt(3, Length(B), 'length');
    CheckEqualStr(A[1], B[1], 'CJK item');
    CheckEqualStr(A[2], B[2], 'emoji item');
  finally
    N.Free;
  end;
  CheckEqualInt(0, Length(JsonToStringArray(nil)), 'nil gives empty');
  N := TJsonNode.NewNull;
  try
    CheckEqualInt(0, Length(JsonToStringArray(N)), 'null gives empty');
  finally
    N.Free;
  end;
  N := TJsonNode.Parse('[1]');
  try
    try
      JsonToStringArray(N);
      Check(False, 'non-string item must raise');
    except
      on EJsonError do Check(True, 'non-string item raises');
    end;
  finally
    N.Free;
  end;
  N := StringArrayToJson(nil);
  try
    CheckEqualStr('[]', N.ToJson, 'empty array');
  finally
    N.Free;
  end;
end;

var
  GArrayNode: TJsonNode;

procedure RaiseInt64OfStrings;
var
  N: TJsonNode;
begin
  N := TJsonNode.Parse('["x"]');
  try
    JsonToInt64Array(N);
  finally
    N.Free;
  end;
end;

procedure RaiseBooleanOfObject;
begin
  JsonToBooleanArray(GArrayNode);
end;

procedure TestScalarArrayHelpers;
var
  N: TJsonNode;
  I: TArray<Int64>;
  D: TArray<Double>;
  B: TArray<Boolean>;
begin
  I := nil;
  SetLength(I, 3);
  I[0] := -1; I[1] := 9000000000; I[2] := 0;
  N := Int64ArrayToJson(I);
  try
    CheckEqualStr('[-1,9000000000,0]', N.ToJson, 'int64 to json');
    I := JsonToInt64Array(N);
    CheckEqualInt(3, Length(I), 'int64 length');
    CheckEqualInt(9000000000, I[1], 'int64 item');
  finally
    N.Free;
  end;
  D := nil;
  SetLength(D, 2);
  D[0] := 0.5; D[1] := -2;
  N := DoubleArrayToJson(D);
  try
    CheckEqualStr('[0.5,-2]', N.ToJson, 'double to json');
    D := JsonToDoubleArray(N);
    CheckEqualFloat(0.5, D[0], 'double item');
    CheckEqualFloat(-2, D[1], 'integer reads as double');
  finally
    N.Free;
  end;
  B := nil;
  SetLength(B, 2);
  B[0] := True; B[1] := False;
  N := BooleanArrayToJson(B);
  try
    CheckEqualStr('[true,false]', N.ToJson, 'boolean to json');
    B := JsonToBooleanArray(N);
    Check(B[0] and not B[1], 'boolean items');
  finally
    N.Free;
  end;
  CheckEqualInt(0, Length(JsonToInt64Array(nil)), 'nil gives empty int64 array');
  CheckRaises(EJsonError, RaiseInt64OfStrings, 'string item in an int64 array raises');
  N := TJsonNode.Parse('{}');
  try
    GArrayNode := N;
    CheckRaises(EJsonError, RaiseBooleanOfObject, 'object is not a boolean array');
  finally
    N.Free;
  end;
end;

procedure TestIsKnownMember;
begin
  Check(IsKnownMember('b', ['a', 'b']), 'listed member');
  Check(not IsKnownMember('B', ['a', 'b']), 'case sensitive');
  Check(not IsKnownMember('x', []), 'empty list');
end;

procedure RunJsonTests;
begin
  RunTest('json scalars', TestScalars);
  RunTest('json numbers keep text', TestNumbersKeepText);
  RunTest('json number errors', TestNumberErrors);
  RunTest('json invalid numbers', TestInvalidNumbers);
  RunTest('json structure errors', TestStructureErrors);
  RunTest('json string errors', TestStringErrors);
  RunTest('json escapes', TestEscapes);
  RunTest('json surrogate pairs', TestSurrogatePairs);
  RunTest('json serialization', TestSerialization);
  RunTest('json object order and lookup', TestObjectOrderAndLookup);
  RunTest('json building', TestBuilding);
  RunTest('json doubles', TestDoubles);
  RunTest('json clone', TestClone);
  RunTest('json depth limit', TestDepthLimit);
  RunTest('json error position', TestErrorPosition);
  RunTest('json accessors raise', TestAccessorsRaise);
  RunTest('utf8 helpers', TestUtf8Helpers);
  RunTest('utf8 invalid input', TestUtf8Invalid);
  RunTest('json unicode round trip', TestUnicodeDocumentRoundTrip);
  RunTest('json non-ANSI member names', TestNonAnsiMemberNames);
  RunTest('json many members', TestManyMembers);
  RunTest('json refused node is freed', TestOwnershipOnWrongKind);
  RunTest('json NewDouble non-finite', TestNewDoubleRejectsNonFinite);
  RunTest('json string array helpers', TestStringArrayHelpers);
  RunTest('json scalar array helpers', TestScalarArrayHelpers);
  RunTest('json known members', TestIsKnownMember);
end;

end.
