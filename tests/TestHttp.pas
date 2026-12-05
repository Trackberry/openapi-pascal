{$IFDEF FPC}{$MODE DELPHIUNICODE}{$H+}{$ENDIF}
unit TestHttp;

interface

procedure RunHttpTests;

implementation

uses
{$IFDEF FPC}{$IFNDEF MSWINDOWS}
  OpenApi.Http.FpHttp,
{$ENDIF}{$ENDIF}
  SysUtils, OpenApi.Types, Classes, OpenApi.Json, OpenApi.Hash, OpenApi.Http, TestHarness;

procedure TestHeaders;
var
  H: THttpHeaders;
begin
  H := THttpHeaders.Create;
  try
    H.Add('Content-Type', 'text/plain');
    H.Add('X-A', '1');
    H.Add('x-a', '2');
    CheckEqualStr('text/plain', H.Value('content-type'), 'case-insensitive lookup');
    CheckEqualStr('1', H.Value('X-A'), 'first value wins');
    CheckEqualInt(3, H.Count, 'count keeps duplicates');
    CheckEqualStr('x-a', H.Names(2), 'original name case kept');
    CheckEqualStr('2', H.Values(2), 'values by index');
    H.SetValue('X-A', '3');
    CheckEqualInt(2, H.Count, 'SetValue replaces all');
    CheckEqualStr('3', H.Value('x-A'), 'new value');
    Check(H.Has('CONTENT-TYPE'), 'Has');
    H.Remove('content-TYPE');
    Check(not H.Has('Content-Type'), 'Remove');
    CheckEqualStr('', H.Value('missing'), 'absent gives empty');
  finally
    H.Free;
  end;
end;

procedure TestHeadersKeepNonAnsiText;
var
  H, C: THttpHeaders;
  Name, Val: string;
begin
  Name := 'X-' + #$4E2D#$6587;
  Val := 'na' + #$00EF + 've ' + #$4E2D#$6587 + ' ' + #$D83D#$DE00;
  H := THttpHeaders.Create;
  C := THttpHeaders.Create;
  try
    H.Add(Name, Val);
    H.Add('X-Emoji', #$D83D#$DE00);
    CheckEqualStr(Val, H.Value(Name), 'CJK header value kept');
    CheckEqualStr(Name, H.Names(0), 'CJK header name kept');
    CheckEqualStr(#$D83D#$DE00, H.Values(1), 'emoji header value kept');
    C.Assign(H);
    CheckEqualStr(Val, C.Values(0), 'Assign keeps it');
    H.Add('X-' + #$4E2D#$6590, 'other');
    Check(H.Has('X-' + #$4E2D#$6590), 'different non-ANSI names stay distinct');
    CheckEqualStr('other', H.Value('X-' + #$4E2D#$6590), 'its value');
    CheckEqualStr(Val, H.Value(Name), 'first one unchanged');
  finally
    C.Free;
    H.Free;
  end;
end;

procedure TestHeadersManyEntries;
var
  H: THttpHeaders;
  I: Integer;
begin
  H := THttpHeaders.Create;
  try
    for I := 0 to 49 do
      H.Add('X-' + Int64ToText(I), Int64ToText(I * 2));
    CheckEqualInt(50, H.Count, 'count');
    H.Remove('X-10');
    H.Remove('x-20');
    CheckEqualInt(48, H.Count, 'two removed');
    CheckEqualStr('X-11', H.Names(10), 'order kept after removal');
    CheckEqualStr('98', H.Value('X-49'), 'last value');
    H.Clear;
    CheckEqualInt(0, H.Count, 'cleared');
    H.Add('A', 'b');
    CheckEqualStr('b', H.Value('a'), 'usable after Clear');
  finally
    H.Free;
  end;
end;

function AddRejected(H: THttpHeaders; const Name, Value: string): Boolean;
begin
  Result := False;
  try
    H.Add(Name, Value);
  except
    on EArgumentException do Result := True;
  end;
end;

procedure TestHeaderInjectionRejected;
var
  H: THttpHeaders;
begin
  H := THttpHeaders.Create;
  try
    Check(AddRejected(H, 'X-A', 'v' + #13#10 + 'X-Injected: 1'), 'CRLF in value');
    Check(AddRejected(H, 'X-A', 'v' + #10 + 'X-Injected: 1'), 'LF in value');
    Check(AddRejected(H, 'X-A', 'v' + #13), 'CR in value');
    Check(AddRejected(H, 'X-A' + #13#10 + 'X-B', 'v'), 'CRLF in name');
    Check(AddRejected(H, 'X-A' + #10, 'v'), 'LF in name');
    Check(AddRejected(H, 'X:A', 'v'), 'colon in name');
    Check(AddRejected(H, '', 'v'), 'empty name');
    CheckEqualInt(0, H.Count, 'nothing was added');
    H.Add('X-Ok', 'tab' + #9 + 'and space is fine');
    try
      H.SetValue('X-Ok', 'bad' + #13#10 + 'X-B: 1');
      Check(False, 'SetValue must reject CRLF');
    except
      on EArgumentException do Check(True, 'SetValue rejects CRLF');
    end;
    CheckEqualStr('tab' + #9 + 'and space is fine', H.Value('X-Ok'), 'failed SetValue keeps the old value');
    CheckEqualInt(1, H.Count, 'count unchanged');
  finally
    H.Free;
  end;
end;

procedure TestRequestResponseDefaults;
var
  Req: THttpRequest;
  Resp: THttpResponse;
begin
  Req := THttpRequest.Create;
  Resp := THttpResponse.Create;
  try
    Check(Req.Headers <> nil, 'request headers');
    Check(Req.TimeoutMs = 100000, 'default timeout');
    Resp.Body := StringToUtf8Bytes('caf' + #$00E9 + #$D83D#$DE00);
    CheckEqualStr('caf' + #$00E9 + #$D83D#$DE00, Resp.BodyText, 'BodyText decodes UTF-8');
  finally
    Req.Free;
    Resp.Free;
  end;
end;

procedure TestTransportErrorFlag;
var
  E: EHttpTransportError;
begin
  E := EHttpTransportError.CreateTransport('x', True);
  try
    Check(E.IsTimeout, 'timeout flag');
    CheckEqualStr('x', ErrorMessage(E), 'message');
  finally
    E.Free;
  end;
end;

{$IFDEF FPC}
procedure TestFpHttpSmoke;
var
  Url: string;
  T: THttpTransport;
  Req: THttpRequest;
  Resp: THttpResponse;
begin
  Url := GetEnvironmentVariable('OPENAPI_PASCAL_HTTP_URL');
  if Url = '' then
  begin
    Skip('OPENAPI_PASCAL_HTTP_URL not set');
    Exit;
  end;
  T := DefaultTransport;
  Req := THttpRequest.Create;
  Resp := THttpResponse.Create;
  try
    Req.Method := 'GET';
    Req.Url := Url;
    Req.TimeoutMs := 10000;
    Req.Headers.Add('Accept', '*/*');
    T.Execute(Req, Resp);
    Check((Resp.StatusCode >= 200) and (Resp.StatusCode < 300),
      'GET ' + Url + ' returned ' + Int64ToText(Resp.StatusCode));
    Check(Resp.Headers.Count > 0, 'response headers parsed');
  finally
    Resp.Free;
    Req.Free;
    T.Free;
  end;
end;

procedure TestFpHttpConnectionRefused;
var
  T: THttpTransport;
  Req: THttpRequest;
  Resp: THttpResponse;
  Raised: Boolean;
begin
  T := DefaultTransport;
  Req := THttpRequest.Create;
  Resp := THttpResponse.Create;
  try
    Req.Method := 'GET';
    Req.Url := 'http://127.0.0.1:1/';
    Req.TimeoutMs := 3000;
    Raised := False;
    try
      T.Execute(Req, Resp);
    except
      on EHttpTransportError do Raised := True;
    end;
    Check(Raised, 'connection refused maps to EHttpTransportError');
  finally
    Resp.Free;
    Req.Free;
    T.Free;
  end;
end;
{$ENDIF}

{ ---- TLS verification (needs the network): OPENAPI_PASCAL_TLS_TESTS=1 ---- }

function TlsTestsEnabled: Boolean;
begin
  Result := GetEnvironmentVariable('OPENAPI_PASCAL_TLS_TESTS') = '1';
  if not Result then
    Skip('OPENAPI_PASCAL_TLS_TESTS not set');
end;

{ Returns True when the request raised EHttpTransportError. }
function TransportRejects(T: THttpTransport; const Url: string; out Msg: string): Boolean;
var
  Req: THttpRequest;
  Resp: THttpResponse;
begin
  Req := THttpRequest.Create;
  Resp := THttpResponse.Create;
  try
    Req.Method := 'GET';
    Req.Url := Url;
    Req.TimeoutMs := 20000;
    Result := False;
    Msg := '';
    try
      T.Execute(Req, Resp);
    except
      on E: EHttpTransportError do
      begin
        Result := True;
        Msg := ErrorMessage(E);
      end;
    end;
  finally
    Resp.Free;
    Req.Free;
  end;
end;

{ True when the message is a certificate rejection (OpenSSL text, or the WinHTTP
  secure-failure codes) and not just a network hiccup. }
function IsCertificateFailure(const Msg: string): Boolean;
var
  L: string;
begin
  L := LowerCase(Msg);
  Result := (Pos('certificate', L) > 0) or (Pos('error 12175', L) > 0) or
    (Pos('error 12037', L) > 0) or (Pos('error 12038', L) > 0) or
    (Pos('error 12044', L) > 0) or (Pos('error 12045', L) > 0) or
    (Pos('error 12157', L) > 0);
end;

var
  { Set once every attempt against badssl.com ended in a network error: the other probes
    skip at once instead of each waiting out its own retries (a blackholed host would
    otherwise eat the CI job's time limit). }
  BadsslUnreachable: Boolean = False;

{ 0 = certificate verdict, 1 = network trouble (socket errors, a handshake that died without
  certificate detail, WinHTTP connect/timeout codes), 2 = a local failure of ours (TLS setup,
  missing OpenSSL, any other WinHTTP error): never a skip. }
function ClassifyFailure(const Msg: string): Integer;
var
  I: Integer;
const
  NetCodes: array[0..3] of string = ('error 12002', 'error 12007', 'error 12029', 'error 12030');
begin
  if (Pos('TLS setup failed', Msg) = 1) or (Pos('TLS verification unavailable', Msg) = 1) or
    (Pos('TLS unavailable', Msg) = 1) then
    Result := 2
  else if IsCertificateFailure(Msg) then
    Result := 0
  else if Pos('TLS handshake failed', Msg) = 1 then
    Result := 1
  else if Pos('TLS ', Msg) = 1 then
    Result := 2
  else if Pos('WinHttp', Msg) > 0 then
  begin
    Result := 2;
    for I := 0 to High(NetCodes) do
      if Pos(NetCodes[I], LowerCase(Msg)) > 0 then
        Result := 1;
  end
  else
    Result := 1;
end;

{ Asks for Url, up to 5 attempts with 1, 2, 4 and 8 seconds between them. badssl.com now and
  then drops connections for reasons that have nothing to do with certificates, so only a
  verdict ends the loop early. Result: 1 = the request succeeded, 0 = rejected for a certificate
  reason, 2 = failed locally, -1 = every attempt failed with a network error (Msg has the last). }
function TlsVerdict(T: THttpTransport; const Url: string; out Msg: string): Integer;
var
  Attempt: Integer;
begin
  Result := -1;
  Msg := '';
  if BadsslUnreachable then
  begin
    Msg := 'badssl.com was unreachable in an earlier test';
    Exit;
  end;
  for Attempt := 1 to 5 do
  begin
    if Attempt > 1 then
      Sleep(1000 shl (Attempt - 2));
    if not TransportRejects(T, Url, Msg) then
    begin
      Result := 1;
      Exit;
    end;
    case ClassifyFailure(Msg) of
      0: begin Result := 0; Exit; end;
      2: begin Result := 2; Exit; end;
    end;
  end;
  BadsslUnreachable := True;
end;

procedure CheckTlsRejected(const Url: string);
var
  T: THttpTransport;
  Msg: string;
begin
  T := DefaultTransport;
  try
    case TlsVerdict(T, Url, Msg) of
      1: Check(False, 'bad certificate was accepted: ' + Url);
      0: Check(True, 'bad certificate rejected: ' + Url);
      2: Check(False, 'failed locally, not a certificate verdict: ' + Msg);
    else
      Skip('no certificate verdict for ' + Url + ' (network? last error: ' + Msg + ')');
    end;
  finally
    T.Free;
  end;
end;

procedure TestTlsExpired;
begin
  if TlsTestsEnabled then
    CheckTlsRejected('https://expired.badssl.com/');
end;

procedure TestTlsSelfSigned;
begin
  if TlsTestsEnabled then
    CheckTlsRejected('https://self-signed.badssl.com/');
end;

procedure TestTlsWrongHost;
begin
  if TlsTestsEnabled then
    CheckTlsRejected('https://wrong.host.badssl.com/');
end;

procedure TestTlsValid;
var
  T: THttpTransport;
  Msg: string;
begin
  if not TlsTestsEnabled then
    Exit;
  T := DefaultTransport;
  try
    case TlsVerdict(T, 'https://badssl.com/', Msg) of
      1: Check(True, 'valid certificate accepted');
      0: Check(False, 'valid certificate rejected: ' + Msg);
      2: Check(False, 'failed locally, not a certificate verdict: ' + Msg);
    else
      Skip('badssl.com unreachable (last error: ' + Msg + ')');
    end;
  finally
    T.Free;
  end;
end;

{$IFDEF FPC}{$IFNDEF MSWINDOWS}
procedure TestTlsFpOptions;
var
  T: TFpHttpTransport;
  Msg: string;
  Attempt: Integer;
  Done: Boolean;
begin
  if not TlsTestsEnabled then
    Exit;
  // a CA file that does not exist: fail closed, never connect unverified
  T := TFpHttpTransport.Create;
  try
    T.CaFile := '/nonexistent/ca.pem';
    Done := False;
    Msg := 'badssl.com was unreachable in an earlier test';
    if not BadsslUnreachable then
      for Attempt := 1 to 5 do
      begin
        if Attempt > 1 then
          Sleep(1000 shl (Attempt - 2));
        if not TransportRejects(T, 'https://badssl.com/', Msg) then
        begin
          Check(False, 'missing CaFile connected anyway');
          Done := True;
          Break;
        end;
        if Pos('CA certificates', Msg) > 0 then
        begin
          Check(True, 'missing CaFile fails closed');
          Done := True;
          Break;
        end;
        if ClassifyFailure(Msg) = 2 then
        begin
          Check(False, 'missing CaFile failed for another local reason: ' + Msg);
          Done := True;
          Break;
        end;
      end;
    if not Done then
    begin
      if not BadsslUnreachable then
        BadsslUnreachable := True;
      Skip('missing CaFile: no verdict (network? last error: ' + Msg + ')');
    end;
  finally
    T.Free;
  end;
  // InsecureSkipVerify is the explicit opt-out
  T := TFpHttpTransport.Create;
  try
    T.InsecureSkipVerify := True;
    case TlsVerdict(T, 'https://self-signed.badssl.com/', Msg) of
      1: Check(True, 'InsecureSkipVerify accepts a self-signed certificate');
      0: Check(False, 'InsecureSkipVerify still verified: ' + Msg);
      2: Check(False, 'failed locally, not a certificate verdict: ' + Msg);
    else
      Skip('InsecureSkipVerify: self-signed.badssl.com unreachable (last error: ' + Msg + ')');
    end;
  finally
    T.Free;
  end;
end;

{ True for a c_rehash directory: it holds <hash>.0 entries. }
function HasHashedCerts(const Dir: string): Boolean;
var
  SR: TSearchRec;
begin
  Result := FindFirst(AnsiString(Dir + '/*.0'), faAnyFile, SR) = 0;
  FindClose(SR);
end;

procedure TestTlsCaFileAndPath;
var
  T: TFpHttpTransport;
  Msg, Bundle, Dir, Other: string;
  Pem: AnsiString;
  FS: TFileStream;
  I: Integer;
const
  Bundles: array[0..3] of string = ('/etc/ssl/cert.pem', '/etc/ssl/certs/ca-certificates.crt',
    '/etc/pki/tls/certs/ca-bundle.crt', '/etc/ssl/ca-bundle.pem');
  Dirs: array[0..1] of string = ('/etc/ssl/certs', '/etc/pki/tls/certs');
begin
  if not TlsTestsEnabled then
    Exit;
  Bundle := '';
  for I := 0 to High(Bundles) do
    if FileExists(Bundles[I]) then
    begin
      Bundle := Bundles[I];
      Break;
    end;
  if Bundle = '' then
    Skip('no system CA bundle file found')
  else
  begin
    T := TFpHttpTransport.Create;
    try
      T.CaFile := Bundle;
      case TlsVerdict(T, 'https://badssl.com/', Msg) of
        1: Check(True, 'CaFile alone accepts a valid certificate');
        0: Check(False, 'CaFile alone rejected a valid certificate: ' + Msg);
        2: Check(False, 'failed locally, not a certificate verdict: ' + Msg);
      else
        Skip('CaFile: badssl.com unreachable (last error: ' + Msg + ')');
      end;
    finally
      T.Free;
    end;
    // a bundle with an unrelated CA only: the chain cannot be built, so it is rejected
    Other := string(GetTempDir) + 'openapi-pascal-unrelated-ca-' + NewUuidV4 + '.pem';
    Pem := AnsiString(
      '-----BEGIN CERTIFICATE-----' + #10 +
      'MIIBbjCCARSgAwIBAgIUdpHsLRUWEKbGsQSs3zwlew8jxiIwCgYIKoZIzj0EAwIw' + #10 +
      'HDEaMBgGA1UEAwwRVW5yZWxhdGVkIFRlc3QgQ0EwIBcNMjYxMjA1MDc1ODEyWhgP' + #10 +
      'MjEyNjExMTEwNzU4MTJaMBwxGjAYBgNVBAMMEVVucmVsYXRlZCBUZXN0IENBMFkw' + #10 +
      'EwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEK6jI/k8GOn3OJJS7B2Ls1iPtj79kyDh4' + #10 +
      'MtnzDG8qZgZ5muRRY/oYglvhtjl24zWDk5R+Ss4DndnWUooVx3DQsaMyMDAwHQYD' + #10 +
      'VR0OBBYEFIdo2iRLBNIZ5/c2qURn9fK8BC/9MA8GA1UdEwEB/wQFMAMBAf8wCgYI' + #10 +
      'KoZIzj0EAwIDSAAwRQIgbGEm7/9tWRUjtPGDUx9nXTLRYuVghB8tOJxOgJjxcLIC' + #10 +
      'IQDW7ZaeHDTaJtFiu6suMmGH6yYurdGY82JvBgO9lofp4Q==' + #10 +
      '-----END CERTIFICATE-----' + #10);
    FS := TFileStream.Create(AnsiString(Other), fmCreate);
    try
      FS.WriteBuffer(Pem[1], Length(Pem));
    finally
      FS.Free;
    end;
    T := TFpHttpTransport.Create;
    try
      T.CaFile := Other;
      case TlsVerdict(T, 'https://badssl.com/', Msg) of
        1: Check(False, 'CaFile with an unrelated CA accepted the certificate');
        0: Check(True, 'CaFile with an unrelated CA rejects');
        2: Check(False, 'failed locally, not a certificate verdict: ' + Msg);
      else
        Skip('CaFile unrelated CA: no verdict (last error: ' + Msg + ')');
      end;
    finally
      T.Free;
      DeleteFile(Other);
    end;
  end;
  Dir := '';
  for I := 0 to High(Dirs) do
    if HasHashedCerts(Dirs[I]) then
    begin
      Dir := Dirs[I];
      Break;
    end;
  if Dir = '' then
    Skip('no hashed CA directory found')
  else
  begin
    T := TFpHttpTransport.Create;
    try
      T.CaPath := Dir;
      case TlsVerdict(T, 'https://badssl.com/', Msg) of
        1: Check(True, 'CaPath alone accepts a valid certificate');
        0: Check(False, 'CaPath alone rejected a valid certificate: ' + Msg);
        2: Check(False, 'failed locally, not a certificate verdict: ' + Msg);
      else
        Skip('CaPath: badssl.com unreachable (last error: ' + Msg + ')');
      end;
    finally
      T.Free;
    end;
  end;
end;
{$ENDIF}{$ENDIF}

procedure RunHttpTests;
begin
  RunTest('http headers', TestHeaders);
  RunTest('http headers keep non-ANSI text', TestHeadersKeepNonAnsiText);
  RunTest('http headers many entries', TestHeadersManyEntries);
  RunTest('http header injection rejected', TestHeaderInjectionRejected);
  RunTest('http request and response', TestRequestResponseDefaults);
  RunTest('http transport error flag', TestTransportErrorFlag);
{$IFDEF FPC}
  RunTest('fphttp connection refused', TestFpHttpConnectionRefused);
  RunTest('fphttp smoke (OPENAPI_PASCAL_HTTP_URL)', TestFpHttpSmoke);
{$ENDIF}
  RunTest('tls rejects expired certificate', TestTlsExpired);
  RunTest('tls rejects self-signed certificate', TestTlsSelfSigned);
  RunTest('tls rejects wrong host name', TestTlsWrongHost);
  RunTest('tls accepts valid certificate', TestTlsValid);
{$IFDEF FPC}{$IFNDEF MSWINDOWS}
  RunTest('tls fphttp options', TestTlsFpOptions);
  RunTest('tls fphttp CaFile and CaPath', TestTlsCaFileAndPath);
{$ENDIF}{$ENDIF}
end;

end.
