{$IFDEF FPC}{$MODE DELPHIUNICODE}{$H+}{$ENDIF}
unit TestHash;

interface

procedure RunHashTests;

implementation

uses
  SysUtils, OpenApi.Json, OpenApi.Hash, OpenApi.Types, TestHarness;

function Bytes(const S: string): TBytes;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(S));
  for I := 1 to Length(S) do
    Result[I - 1] := Ord(S[I]);
end;

function RepeatByte(Value: Byte; Count: Integer): TBytes;
begin
  Result := nil;
  SetLength(Result, Count);
  if Count > 0 then
    FillChar(Result[0], Count, Value);
end;

function Hex(const B: TBytes): string;
const
  Digits: string = '0123456789abcdef';
var
  I: Integer;
begin
  Result := '';
  for I := 0 to Length(B) - 1 do
    Result := Result + Digits[1 + (B[I] shr 4)] + Digits[1 + (B[I] and $F)];
end;

function FromHex(const S: string): TBytes;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(S) div 2);
  for I := 0 to Length(Result) - 1 do
    Result[I] := StrToInt(AnsiString('$' + Copy(S, I * 2 + 1, 2)));
end;

procedure TestSha256Vectors;
var
  Million: TBytes;
begin
  CheckEqualStr('e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
    Hex(Sha256(nil)), 'empty');
  CheckEqualStr('ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    Hex(Sha256(Bytes('abc'))), 'abc');
  CheckEqualStr('248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1',
    Hex(Sha256(Bytes('abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq'))), 'two-block message');
  CheckEqualStr('cf5b16a778af8380036ce59e7b0492370b249b11e8f07a51afac45037afee9d1',
    Hex(Sha256(Bytes('abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu'))),
    '896-bit message');
  Million := RepeatByte(Ord('a'), 1000000);
  CheckEqualStr('cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0',
    Hex(Sha256(Million)), 'one million a');
end;

procedure TestSha256PaddingBoundaries;
begin
  // 55, 56, 63, 64 byte messages exercise the padding edge cases
  CheckEqualStr('9f4390f8d30c2dd92ec9f095b65e2b9ae9b0a925a5258e241c9f1e910f734318',
    Hex(Sha256(RepeatByte(Ord('a'), 55))), '55 bytes');
  CheckEqualStr('b35439a4ac6f0948b6d6f9e3c6af0f5f590ce20f1bde7090ef7970686ec6738a',
    Hex(Sha256(RepeatByte(Ord('a'), 56))), '56 bytes');
  CheckEqualStr('ffe054fe7ae0cb6dc65c3af9b61d5209f439851db43d0ba5997337df154668eb',
    Hex(Sha256(RepeatByte(Ord('a'), 64))), '64 bytes');
end;

procedure TestHmacRfc4231;
begin
  // test case 1
  CheckEqualStr('b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7',
    Hex(HmacSha256(RepeatByte($0B, 20), Bytes('Hi There'))), 'RFC 4231 case 1');
  // test case 2
  CheckEqualStr('5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843',
    Hex(HmacSha256(Bytes('Jefe'), Bytes('what do ya want for nothing?'))), 'RFC 4231 case 2');
  // test case 3
  CheckEqualStr('773ea91e36800e46854db8ebd09181a72959098b3ef8c122d9635514ced565fe',
    Hex(HmacSha256(RepeatByte($AA, 20), RepeatByte($DD, 50))), 'RFC 4231 case 3');
  // test case 4
  CheckEqualStr('82558a389a443c0ea4cc819899f2083a85f0faa3e578f8077a2e3ff46729665b',
    Hex(HmacSha256(FromHex('0102030405060708090a0b0c0d0e0f10111213141516171819'),
      RepeatByte($CD, 50))), 'RFC 4231 case 4');
  // test case 6: key longer than the block size
  CheckEqualStr('60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54',
    Hex(HmacSha256(RepeatByte($AA, 131),
      Bytes('Test Using Larger Than Block-Size Key - Hash Key First'))), 'RFC 4231 case 6');
  // test case 7: long key and long data
  CheckEqualStr('9b09ffa71b942fcb27635fbcd5b0e944bfdc63644f0713938a7f51535c3a35e2',
    Hex(HmacSha256(RepeatByte($AA, 131),
      Bytes('This is a test using a larger than block-size key and a larger than block-size data. The key needs to be hashed before being used by the HMAC algorithm.'))),
    'RFC 4231 case 7');
end;

procedure TestBase64Encode;
begin
  CheckEqualStr('', Base64Encode(nil), 'empty');
  CheckEqualStr('Zg==', Base64Encode(Bytes('f')), 'f');
  CheckEqualStr('Zm8=', Base64Encode(Bytes('fo')), 'fo');
  CheckEqualStr('Zm9v', Base64Encode(Bytes('foo')), 'foo');
  CheckEqualStr('Zm9vYg==', Base64Encode(Bytes('foob')), 'foob');
  CheckEqualStr('Zm9vYmE=', Base64Encode(Bytes('fooba')), 'fooba');
  CheckEqualStr('Zm9vYmFy', Base64Encode(Bytes('foobar')), 'foobar');
  CheckEqualStr('+/+/', Base64Encode(FromHex('fbffbf')), 'standard alphabet uses + and /');
end;

function B64Fails(const S: string): Boolean;
begin
  Result := False;
  try
    Base64Decode(S);
  except
    on EConvertError do
      Result := True;
  end;
end;

procedure TestBase64Decode;
begin
  CheckEqualStr('foobar', Utf8BytesToString(Base64Decode('Zm9vYmFy')), 'foobar');
  CheckEqualStr('fooba', Utf8BytesToString(Base64Decode('Zm9vYmE=')), 'fooba');
  CheckEqualStr('foob', Utf8BytesToString(Base64Decode('Zm9vYg==')), 'foob');
  CheckEqualInt(0, Length(Base64Decode('')), 'empty');
  CheckEqualStr('fbffbf', Hex(Base64Decode('+/+/')), 'plus and slash');
  Check(B64Fails('Zm9v YmFy'), 'space rejected');
  Check(B64Fails('Zm9vYmFy' + #10), 'newline rejected');
  Check(B64Fails('Zm9'), 'bad length rejected');
  Check(B64Fails('Zm9vYmE'), 'missing padding rejected');
  Check(B64Fails('Zg=a'), 'padding in the middle rejected');
  Check(B64Fails('Z==='), 'too much padding rejected');
  Check(B64Fails('Zm-_'), 'url-safe alphabet rejected');
  Check(B64Fails('Zm9v!mFy'), 'invalid char rejected');
  Check(B64Fails('=Zm9'), 'leading padding rejected');
end;

procedure TestBase64RoundTrip;
var
  B: TBytes;
  I, L: Integer;
begin
  for L := 0 to 40 do
  begin
    B := nil;
    SetLength(B, L);
    for I := 0 to L - 1 do
      B[I] := Byte(I * 37 + L);
    Check(ConstantTimeEquals(B, Base64Decode(Base64Encode(B))), 'round trip length ' + Int64ToText(L));
  end;
end;

procedure TestConstantTimeEquals;
begin
  Check(ConstantTimeEquals(Bytes('abc'), Bytes('abc')), 'equal');
  Check(not ConstantTimeEquals(Bytes('abc'), Bytes('abd')), 'differs in last byte');
  Check(not ConstantTimeEquals(Bytes('abc'), Bytes('xbc')), 'differs in first byte');
  Check(not ConstantTimeEquals(Bytes('abc'), Bytes('abcd')), 'different length');
  Check(ConstantTimeEquals(nil, nil), 'both empty');
end;

procedure TestUuid;
var
  U, V: string;
  I: Integer;
begin
  U := NewUuidV4;
  V := NewUuidV4;
  CheckEqualInt(36, Length(U), 'length');
  Check((U[9] = '-') and (U[14] = '-') and (U[19] = '-') and (U[24] = '-'), 'dashes');
  CheckEqualStr('4', U[15], 'version nibble');
  Check(Pos(U[20], '89ab') > 0, 'variant nibble');
  Check(U = LowerCase(U), 'lowercase');
  for I := 1 to Length(U) do
    if (I <> 9) and (I <> 14) and (I <> 19) and (I <> 24) then
      Check(Pos(U[I], '0123456789abcdef') > 0, 'hex digit at ' + Int64ToText(I));
  Check(U <> V, 'two UUIDs differ');
end;

procedure RunHashTests;
begin
  RunTest('sha256 FIPS 180-2 vectors', TestSha256Vectors);
  RunTest('sha256 padding boundaries', TestSha256PaddingBoundaries);
  RunTest('hmac-sha256 RFC 4231', TestHmacRfc4231);
  RunTest('base64 encode', TestBase64Encode);
  RunTest('base64 decode', TestBase64Decode);
  RunTest('base64 round trip', TestBase64RoundTrip);
  RunTest('constant time equals', TestConstantTimeEquals);
  RunTest('uuid v4', TestUuid);
end;

end.
