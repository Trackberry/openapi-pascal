{$IFDEF FPC}{$MODE DELPHIUNICODE}{$H+}{$ENDIF}
unit TestHttp;

interface

procedure RunHttpTests;

implementation

uses
  SysUtils, OpenApi.Json, OpenApi.Http, TestHarness;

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
    CheckEqualStr('x', E.Message, 'message');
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
      'GET ' + Url + ' returned ' + IntToStr(Resp.StatusCode));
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

procedure RunHttpTests;
begin
  RunTest('http headers', TestHeaders);
  RunTest('http request and response', TestRequestResponseDefaults);
  RunTest('http transport error flag', TestTransportErrorFlag);
{$IFDEF FPC}
  RunTest('fphttp connection refused', TestFpHttpConnectionRefused);
  RunTest('fphttp smoke (OPENAPI_PASCAL_HTTP_URL)', TestFpHttpSmoke);
{$ENDIF}
end;

end.
