{$IFDEF FPC}{$MODE DELPHIUNICODE}{$H+}{$ENDIF}
unit TestClient;

interface

procedure RunClientTests;

implementation

uses
  SysUtils, Generics.Collections, OpenApi.Json, OpenApi.Http, OpenApi.Client, OpenApi.Types, TestHarness;

type
  TOutcome = class
  public
    Status: Integer;
    HeaderName, HeaderValue: string;   // one optional header
    Body: string;
    IsError: Boolean;
    IsTimeout: Boolean;
  end;

  TSeenRequest = class
  public
    Method, Url: string;
    Headers: THttpHeaders;
    Body: string;
    constructor Create;
    destructor Destroy; override;
  end;

  { Replays scripted outcomes; the last one repeats when the script runs out. }
  TFakeTransport = class(THttpTransport)
  public
    Script: TObjectList<TOutcome>;
    Seen: TObjectList<TSeenRequest>;
    constructor Create;
    destructor Destroy; override;
    procedure AddResponse(Status: Integer; const HName, HValue, Body: string);
    procedure AddError(IsTimeout: Boolean);
    procedure Execute(Request: THttpRequest; Response: THttpResponse); override;
  end;

  TTestClient = class(TApiClientBase)
  public
    Sleeps: TList<Integer>;
    RandomValue: Double;
    FakeNow: TDateTime;
    constructor Create(Options: TApiClientOptions; Transport: THttpTransport);
    destructor Destroy; override;
  protected
    procedure Sleep(Ms: Integer); override;
    function Random: Double; override;
    function UtcNow: TDateTime; override;
  end;

  TPrepClient = class(TTestClient)
  protected
    procedure PrepareRequest(Request: THttpRequest); override;
  end;

constructor TSeenRequest.Create;
begin
  inherited Create;
  Headers := THttpHeaders.Create;
end;

destructor TSeenRequest.Destroy;
begin
  Headers.Free;
  inherited Destroy;
end;

constructor TFakeTransport.Create;
begin
  inherited Create;
  Script := TObjectList<TOutcome>.Create(True);
  Seen := TObjectList<TSeenRequest>.Create(True);
end;

destructor TFakeTransport.Destroy;
begin
  Script.Free;
  Seen.Free;
  inherited Destroy;
end;

procedure TFakeTransport.AddResponse(Status: Integer; const HName, HValue, Body: string);
var
  O: TOutcome;
begin
  O := TOutcome.Create;
  O.Status := Status;
  O.HeaderName := HName;
  O.HeaderValue := HValue;
  O.Body := Body;
  Script.Add(O);
end;

procedure TFakeTransport.AddError(IsTimeout: Boolean);
var
  O: TOutcome;
begin
  O := TOutcome.Create;
  O.IsError := True;
  O.IsTimeout := IsTimeout;
  Script.Add(O);
end;

procedure TFakeTransport.Execute(Request: THttpRequest; Response: THttpResponse);
var
  S: TSeenRequest;
  O: TOutcome;
  Idx: Integer;
begin
  S := TSeenRequest.Create;
  S.Method := Request.Method;
  S.Url := Request.Url;
  S.Headers.Assign(Request.Headers);
  S.Body := Utf8BytesToString(Request.Body);
  Seen.Add(S);
  Idx := Seen.Count - 1;
  if Idx >= Script.Count then
    Idx := Script.Count - 1;
  O := Script[Idx];
  if O.IsError then
    raise EHttpTransportError.CreateTransport('scripted failure', O.IsTimeout);
  Response.StatusCode := O.Status;
  if O.HeaderName <> '' then
    Response.Headers.Add(O.HeaderName, O.HeaderValue);
  Response.Body := StringToUtf8Bytes(O.Body);
end;

constructor TTestClient.Create(Options: TApiClientOptions; Transport: THttpTransport);
begin
  inherited Create(Options, Transport, False);
  Sleeps := TList<Integer>.Create;
  RandomValue := 0.5;
  FakeNow := EncodeDate(1994, 11, 6) + EncodeTime(8, 49, 7, 0);
end;

destructor TTestClient.Destroy;
begin
  Sleeps.Free;
  inherited Destroy;
end;

procedure TTestClient.Sleep(Ms: Integer);
begin
  Sleeps.Add(Ms);
end;

function TTestClient.Random: Double;
begin
  Result := RandomValue;
end;

function TTestClient.UtcNow: TDateTime;
begin
  Result := FakeNow;
end;

procedure TPrepClient.PrepareRequest(Request: THttpRequest);
begin
  Request.Headers.SetValue('Authorization', 'Bearer test');
  Request.Headers.SetValue('Idempotency-Key', 'k1');
end;

{ ---- helpers ---- }

type
  TRig = class
  public
    Options: TApiClientOptions;
    Transport: TFakeTransport;
    Client: TTestClient;
    constructor Create(MaxRetries: Integer);
    destructor Destroy; override;
    function Calls: Integer;
    function SleepAt(I: Integer): Integer;
    function Seen(I: Integer): TSeenRequest;
  end;

constructor TRig.Create(MaxRetries: Integer);
begin
  inherited Create;
  Options := TApiClientOptions.Create;
  Options.BaseUrl := 'https://api.example.test';
  Options.MaxRetries := MaxRetries;
  Options.UserAgent := 'rt-tests/1';
  Transport := TFakeTransport.Create;
  Client := TTestClient.Create(Options, Transport);
end;

destructor TRig.Destroy;
begin
  Client.Free;
  Transport.Free;
  Options.Free;
  inherited Destroy;
end;

function TRig.Calls: Integer;
begin
  Result := Transport.Seen.Count;
end;

function TRig.SleepAt(I: Integer): Integer;
begin
  Result := Client.Sleeps[I];
end;

function TRig.Seen(I: Integer): TSeenRequest;
begin
  Result := Transport.Seen[I];
end;

function IdemHeaders: THttpHeaders;
begin
  Result := THttpHeaders.Create;
  Result.Add('Idempotency-Key', 'abc');
end;

{ ---- Retry-After parsing ---- }

procedure TestRetryAfterParsing;
var
  Now0: TDateTime;
begin
  Now0 := EncodeDate(1994, 11, 6) + EncodeTime(8, 49, 7, 0);
  CheckEqualInt(120000, ParseRetryAfterMs('120', Now0), 'seconds');
  CheckEqualInt(0, ParseRetryAfterMs('0', Now0), 'zero');
  CheckEqualInt(3000, ParseRetryAfterMs(' 3 ', Now0), 'trimmed');
  CheckEqualInt(30000, ParseRetryAfterMs('Sun, 06 Nov 1994 08:49:37 GMT', Now0), 'http date');
  CheckEqualInt(0, ParseRetryAfterMs('Sun, 06 Nov 1994 08:00:00 GMT', Now0), 'past date is 0');
  CheckEqualInt(-1, ParseRetryAfterMs('', Now0), 'empty');
  CheckEqualInt(-1, ParseRetryAfterMs('soon', Now0), 'garbage');
  CheckEqualInt(-1, ParseRetryAfterMs('Sun, 32 Nov 1994 08:49:37 GMT', Now0), 'bad day');
  CheckEqualInt(-1, ParseRetryAfterMs('Sun, 06 Foo 1994 08:49:37 GMT', Now0), 'bad month');
  CheckEqualInt(-1, ParseRetryAfterMs('-5', Now0), 'negative');
end;

{ ---- retry behaviour ---- }

procedure TestSuccessNoRetry;
var
  R: TRig;
  Resp: THttpResponse;
begin
  R := TRig.Create(3);
  try
    R.Transport.AddResponse(200, '', '', '{"ok":true}');
    Resp := R.Client.Send('get', '/v1/things?a=1', nil, nil);
    try
      CheckEqualInt(200, Resp.StatusCode, 'status');
      CheckEqualStr('{"ok":true}', Resp.BodyText, 'body');
    finally
      Resp.Free;
    end;
    CheckEqualInt(1, R.Calls, 'one call');
    CheckEqualInt(0, R.Client.Sleeps.Count, 'no sleep');
    CheckEqualStr('GET', R.Seen(0).Method, 'method upper-cased');
    CheckEqualStr('https://api.example.test/v1/things?a=1', R.Seen(0).Url, 'url');
    CheckEqualStr('rt-tests/1', R.Seen(0).Headers.Value('user-agent'), 'user agent');
    CheckEqualStr('application/json', R.Seen(0).Headers.Value('Accept'), 'accept');
    Check(not R.Seen(0).Headers.Has('Content-Type'), 'no content type without body');
  finally
    R.Free;
  end;
end;

procedure Test429RetryAfterSeconds;
var
  R: TRig;
  Resp: THttpResponse;
begin
  R := TRig.Create(3);
  try
    R.Transport.AddResponse(429, 'Retry-After', '2', '');
    R.Transport.AddResponse(200, '', '', 'done');
    Resp := R.Client.Send('GET', '/x', nil, nil);
    Resp.Free;
    CheckEqualInt(2, R.Calls, 'two calls');
    CheckEqualInt(1, R.Client.Sleeps.Count, 'one sleep');
    CheckEqualInt(2000, R.SleepAt(0), 'slept Retry-After seconds');
  finally
    R.Free;
  end;
end;

procedure TestRetryAfterHttpDate;
var
  R: TRig;
  Resp: THttpResponse;
begin
  R := TRig.Create(3);
  try
    R.Transport.AddResponse(503, 'Retry-After', 'Sun, 06 Nov 1994 08:49:37 GMT', '');
    R.Transport.AddResponse(200, '', '', '');
    Resp := R.Client.Send('GET', '/x', nil, nil);
    Resp.Free;
    CheckEqualInt(30000, R.SleepAt(0), 'slept until the HTTP date (equal to the cap is allowed)');
  finally
    R.Free;
  end;
end;

procedure Test503ThenOk;
var
  R: TRig;
  Resp: THttpResponse;
begin
  R := TRig.Create(3);
  try
    R.Transport.AddResponse(503, '', '', 'busy');
    R.Transport.AddResponse(200, '', '', 'fine');
    Resp := R.Client.Send('GET', '/x', nil, nil);
    try
      CheckEqualStr('fine', Resp.BodyText, 'second response returned');
    finally
      Resp.Free;
    end;
    CheckEqualInt(2, R.Calls, 'two calls');
    CheckEqualInt(250, R.SleepAt(0), 'full jitter: 0.5 * 500');
  finally
    R.Free;
  end;
end;

procedure TestBackoffGrowthAndCap;
var
  R: TRig;
begin
  R := TRig.Create(5);
  try
    R.Options.MaxRetryDelayMs := 1500;
    R.Transport.AddResponse(502, '', '', '');
    try
      R.Client.Send('GET', '/x', nil, nil).Free;
      Check(False, 'must raise');
    except
      on E: EApiError do CheckEqualInt(502, E.StatusCode, 'status in error');
    end;
    CheckEqualInt(6, R.Calls, 'MaxRetries + 1 calls');
    CheckEqualInt(5, R.Client.Sleeps.Count, 'five sleeps');
    CheckEqualInt(250, R.SleepAt(0), 'attempt 0: 0.5 * 500');
    CheckEqualInt(500, R.SleepAt(1), 'attempt 1: 0.5 * 1000');
    CheckEqualInt(750, R.SleepAt(2), 'attempt 2: 0.5 * min(1500, 2000)');
    CheckEqualInt(750, R.SleepAt(3), 'attempt 3 capped');
    CheckEqualInt(750, R.SleepAt(4), 'attempt 4 capped');
  finally
    R.Free;
  end;
end;

procedure TestJitterBounds;
var
  R: TRig;
begin
  R := TRig.Create(1);
  try
    R.Client.RandomValue := 0.0;
    R.Transport.AddResponse(503, '', '', '');
    try
      R.Client.Send('GET', '/x', nil, nil).Free;
    except
      on EApiError do ;
    end;
    CheckEqualInt(0, R.SleepAt(0), 'random 0 gives no wait');
  finally
    R.Free;
  end;
  R := TRig.Create(1);
  try
    R.Client.RandomValue := 0.999999;
    R.Transport.AddResponse(503, '', '', '');
    try
      R.Client.Send('GET', '/x', nil, nil).Free;
    except
      on EApiError do ;
    end;
    Check(R.SleepAt(0) < 500, 'jitter stays below the cap');
    Check(R.SleepAt(0) >= 499, 'jitter close to the cap');
  finally
    R.Free;
  end;
end;

procedure TestPostWithoutKeyNotRetried;
var
  R: TRig;
begin
  R := TRig.Create(3);
  try
    R.Transport.AddResponse(503, '', '', 'no');
    R.Transport.AddResponse(200, '', '', 'yes');
    try
      R.Client.Send('POST', '/x', nil, nil).Free;
      Check(False, 'must raise');
    except
      on E: EApiError do
      begin
        CheckEqualInt(503, E.StatusCode, 'status');
        CheckEqualStr('no', E.ResponseBody, 'body');
      end;
    end;
    CheckEqualInt(1, R.Calls, 'one call');
    CheckEqualInt(0, R.Client.Sleeps.Count, 'no sleep');
  finally
    R.Free;
  end;
end;

procedure TestPostWithKeyRetried;
var
  R: TRig;
  H: THttpHeaders;
  Body: TJsonNode;
  Resp: THttpResponse;
begin
  R := TRig.Create(3);
  H := IdemHeaders;
  Body := TJsonNode.Parse('{"n":"caf' + #$00E9 + '"}');
  try
    R.Transport.AddResponse(503, '', '', '');
    R.Transport.AddResponse(429, '', '', '');
    R.Transport.AddResponse(200, '', '', '');
    Resp := R.Client.Send('POST', '/x', Body, H);
    Resp.Free;
    CheckEqualInt(3, R.Calls, 'three calls');
    CheckEqualStr(R.Seen(0).Body, R.Seen(1).Body, 'body resent unchanged (1)');
    CheckEqualStr(R.Seen(0).Body, R.Seen(2).Body, 'body resent unchanged (2)');
    CheckEqualStr('{"n":"caf' + #$00E9 + '"}', R.Seen(2).Body, 'body content');
    CheckEqualStr('application/json', R.Seen(2).Headers.Value('Content-Type'), 'content type');
    CheckEqualStr('abc', R.Seen(2).Headers.Value('Idempotency-Key'), 'same key every attempt');
  finally
    Body.Free;
    H.Free;
    R.Free;
  end;
end;

procedure TestRetryAfterAboveCapRaises;
var
  R: TRig;
  Raised: Boolean;
begin
  R := TRig.Create(3);
  try
    R.Transport.AddResponse(429, 'Retry-After', '120', 'slow down');
    R.Transport.AddResponse(200, '', '', '');
    Raised := False;
    try
      R.Client.Send('GET', '/x', nil, nil).Free;
    except
      on E: EApiError do
      begin
        Raised := True;
        CheckEqualInt(429, E.StatusCode, 'status');
        CheckEqualInt(120000, E.RetryAfterMs, 'RetryAfterMs set');
        CheckEqualStr('120', E.Headers.Value('retry-after'), 'headers copied');
        CheckEqualStr('slow down', E.ResponseBody, 'body');
      end;
    end;
    Check(Raised, 'raised');
    CheckEqualInt(1, R.Calls, 'no retry');
    CheckEqualInt(0, R.Client.Sleeps.Count, 'no sleep');
  finally
    R.Free;
  end;
end;

procedure TestRetryAfterAbsentIsMinusOne;
var
  R: TRig;
begin
  R := TRig.Create(0);
  try
    R.Transport.AddResponse(404, '', '', '{"error":"nope"}');
    try
      R.Client.Send('GET', '/x', nil, nil).Free;
      Check(False, 'must raise');
    except
      on E: EApiError do
      begin
        CheckEqualInt(404, E.StatusCode, 'status');
        CheckEqualInt(-1, E.RetryAfterMs, 'RetryAfterMs is -1');
        Check(Pos('404', ErrorMessage(E)) > 0, 'message has the status');
      end;
    end;
    CheckEqualInt(1, R.Calls, 'one call');
  finally
    R.Free;
  end;
end;

procedure TestNonRetryableStatus;
var
  R: TRig;
begin
  R := TRig.Create(3);
  try
    R.Transport.AddResponse(500, '', '', '');
    R.Transport.AddResponse(200, '', '', '');
    try
      R.Client.Send('GET', '/x', nil, nil).Free;
      Check(False, 'must raise');
    except
      on E: EApiError do CheckEqualInt(500, E.StatusCode, 'status');
    end;
    CheckEqualInt(1, R.Calls, '500 is not retried by default');
  finally
    R.Free;
  end;
end;

procedure TestTransportErrorRetried;
var
  R: TRig;
  Resp: THttpResponse;
begin
  R := TRig.Create(3);
  try
    R.Transport.AddError(False);
    R.Transport.AddError(True);
    R.Transport.AddResponse(200, '', '', 'back');
    Resp := R.Client.Send('GET', '/x', nil, nil);
    try
      CheckEqualStr('back', Resp.BodyText, 'recovered');
    finally
      Resp.Free;
    end;
    CheckEqualInt(3, R.Calls, 'three calls');
    CheckEqualInt(2, R.Client.Sleeps.Count, 'two sleeps');
  finally
    R.Free;
  end;
end;

procedure TestTransportErrorGivesUp;
var
  R: TRig;
  Raised: Boolean;
begin
  R := TRig.Create(2);
  try
    R.Transport.AddError(True);
    Raised := False;
    try
      R.Client.Send('GET', '/x', nil, nil).Free;
    except
      on E: EHttpTransportError do
      begin
        Raised := True;
        Check(E.IsTimeout, 'IsTimeout preserved');
      end;
    end;
    Check(Raised, 'transport error surfaces');
    CheckEqualInt(3, R.Calls, 'MaxRetries + 1 calls');
  finally
    R.Free;
  end;
end;

procedure TestTransportErrorPostNotRetried;
var
  R: TRig;
  Raised: Boolean;
begin
  R := TRig.Create(3);
  try
    R.Transport.AddError(False);
    R.Transport.AddResponse(200, '', '', '');
    Raised := False;
    try
      R.Client.Send('POST', '/x', nil, nil).Free;
    except
      on EHttpTransportError do Raised := True;
    end;
    Check(Raised, 'raised');
    CheckEqualInt(1, R.Calls, 'one call');
  finally
    R.Free;
  end;
end;

procedure TestAttemptsNeverExceedLimit;
var
  R: TRig;
  Max: Integer;
begin
  for Max := 0 to 4 do
  begin
    R := TRig.Create(Max);
    try
      R.Transport.AddResponse(503, '', '', '');
      try
        R.Client.Send('GET', '/x', nil, nil).Free;
      except
        on EApiError do ;
      end;
      CheckEqualInt(Max + 1, R.Calls, 'status failures, MaxRetries ' + Int64ToText(Max));
    finally
      R.Free;
    end;
    R := TRig.Create(Max);
    try
      R.Transport.AddError(False);
      try
        R.Client.Send('GET', '/x', nil, nil).Free;
      except
        on EHttpTransportError do ;
      end;
      CheckEqualInt(Max + 1, R.Calls, 'transport failures, MaxRetries ' + Int64ToText(Max));
    finally
      R.Free;
    end;
  end;
end;

procedure TestPrepareRequestHook;
var
  Options: TApiClientOptions;
  T: TFakeTransport;
  C: TPrepClient;
begin
  Options := TApiClientOptions.Create;
  Options.BaseUrl := 'http://h.test';
  T := TFakeTransport.Create;
  C := TPrepClient.Create(Options, T);
  try
    T.AddResponse(503, '', '', '');
    T.AddResponse(200, '', '', '');
    C.Send('POST', '/p', nil, nil).Free;
    CheckEqualInt(2, T.Seen.Count, 'key added by the hook makes POST retryable');
    CheckEqualStr('Bearer test', TSeenRequest(T.Seen[1]).Headers.Value('Authorization'), 'auth header');
  finally
    C.Free;
    T.Free;
    Options.Free;
  end;
end;

procedure TestExtraHeadersOverrideDefaults;
var
  R: TRig;
  H: THttpHeaders;
begin
  R := TRig.Create(0);
  H := THttpHeaders.Create;
  try
    H.Add('accept', 'text/csv');
    H.Add('X-Trace', '1');
    H.Add('X-Trace', '2');
    R.Transport.AddResponse(200, '', '', '');
    R.Client.Send('GET', '/x', nil, H).Free;
    CheckEqualStr('text/csv', R.Seen(0).Headers.Value('Accept'), 'Accept replaced');
    CheckEqualInt(1, Length(R.Seen(0).Headers.Value('Accept')) - 7, 'only one Accept');
    CheckEqualStr('1', R.Seen(0).Headers.Value('X-Trace'), 'first trace');
    Check(R.Seen(0).Headers.Count = 4, 'User-Agent, Accept, two X-Trace');
  finally
    H.Free;
    R.Free;
  end;
end;

procedure TestSendJson;
var
  R: TRig;
  N: TJsonNode;
  Raised: Boolean;
begin
  R := TRig.Create(0);
  try
    R.Transport.AddResponse(200, '', '', '{"a":[1,2]}');
    N := R.Client.SendJson('GET', '/x', nil, nil);
    try
      CheckEqualInt(2, N.Find('a').Count, 'parsed body');
    finally
      N.Free;
    end;
  finally
    R.Free;
  end;
  R := TRig.Create(0);
  try
    R.Transport.AddResponse(204, '', '', '');
    Check(R.Client.SendJson('DELETE', '/x', nil, nil) = nil, '204 gives nil');
  finally
    R.Free;
  end;
  R := TRig.Create(0);
  try
    R.Transport.AddResponse(200, '', '', '');
    Check(R.Client.SendJson('GET', '/x', nil, nil) = nil, 'empty body gives nil');
  finally
    R.Free;
  end;
  R := TRig.Create(0);
  try
    R.Transport.AddResponse(200, '', '', '{bad');
    Raised := False;
    try
      R.Client.SendJson('GET', '/x', nil, nil).Free;
    except
      on EJsonError do Raised := True;
    end;
    Check(Raised, 'bad JSON raises EJsonError');
  finally
    R.Free;
  end;
end;

procedure TestOwnedTransportFreed;
var
  Options: TApiClientOptions;
  C: TApiClientBase;
begin
  // no crash on destroy with OwnsTransport = True
  Options := TApiClientOptions.Create;
  try
    Check(Options.MaxRetries = 3, 'default MaxRetries');
    Check(Options.MaxRetryDelayMs = 30000, 'default MaxRetryDelayMs');
    Check(Options.TimeoutMs = 100000, 'default TimeoutMs');
    C := TApiClientBase.Create(Options, TFakeTransport.Create, True);
    C.Free;
  finally
    Options.Free;
  end;
end;

{ ---- query builder ---- }

procedure TestQueryBuilder;
var
  Q: TQueryBuilder;
  L: TArray<string>;
begin
  Q := TQueryBuilder.Create;
  try
    CheckEqualStr('', Q.ToQueryString, 'empty');
    Q.Add('q', 'hello world');
    CheckEqualStr('?q=hello%20world', Q.ToQueryString, 'space is %20');
    Q.Add('city', 'Z' + #$00FC + 'rich');
    Q.Add('face', #$D83D#$DE00);
    Q.Add('cur', #$20AC);
    CheckEqualStr('?q=hello%20world&city=Z%C3%BCrich&face=%F0%9F%98%80&cur=%E2%82%AC', Q.ToQueryString,
      'unicode as UTF-8 percent bytes');
  finally
    Q.Free;
  end;
  Q := TQueryBuilder.Create;
  try
    Q.Add('a&b', 'c=d+e/f?g#h');
    Q.Add('keep', 'AZaz09-._~');
    Q.Add('pct', '100%');
    Q.Add('empty', '');
    CheckEqualStr('?a%26b=c%3Dd%2Be%2Ff%3Fg%23h&keep=AZaz09-._~&pct=100%25&empty=', Q.ToQueryString,
      'reserved characters encoded, unreserved kept');
  finally
    Q.Free;
  end;
  Q := TQueryBuilder.Create;
  L := nil;
  try
    SetLength(L, 2);
    L[0] := 'a';
    L[1] := 'b c';
    Q.AddArray('tag', L);
    Q.AddArray('none', nil);
    Q.AddInt64('n', -42);
    Q.AddInt64('big', 9223372036854775807);
    Q.AddBoolean('t', True);
    Q.AddBoolean('f', False);
    CheckEqualStr('?tag=a&tag=b%20c&n=-42&big=9223372036854775807&t=true&f=false', Q.ToQueryString,
      'arrays explode, scalars formatted');
  finally
    Q.Free;
  end;
end;

procedure TestQueryBuilderStringArray;
var
  Q: TQueryBuilder;
  A: TArray<string>;
begin
  Q := TQueryBuilder.Create;
  try
    A := nil;
    SetLength(A, 3);
    A[0] := 'a';
    A[1] := 'b c';
    A[2] := 'na' + #$00EF + 've' + #$4E2D + #$D83D#$DE00;
    Q.AddArray('tag', A);
    Q.AddArray('none', nil);
    Q.Add(#$4E2D#$6587, #$D83D#$DE00);
    CheckEqualStr('?tag=a&tag=b%20c&tag=na%C3%AFve%E4%B8%AD%F0%9F%98%80&%E4%B8%AD%E6%96%87=%F0%9F%98%80',
      Q.ToQueryString, 'non-ANSI array items and names survive');
  finally
    Q.Free;
  end;
end;

procedure TestEncodePathSegment;
begin
  CheckEqualStr('abc-1.2_3~', EncodePathSegment('abc-1.2_3~'), 'unreserved');
  CheckEqualStr('a%2Fb%20c', EncodePathSegment('a/b c'), 'slash and space');
  CheckEqualStr('caf%C3%A9', EncodePathSegment('caf' + #$00E9), 'accent');
  CheckEqualStr('%F0%9F%98%80', EncodePathSegment(#$D83D#$DE00), 'non-BMP');
  CheckEqualStr('%3F%23%25', EncodePathSegment('?#%'), 'delimiters');
  CheckEqualStr('', EncodePathSegment(''), 'empty');
  CheckEqualStr('%2E', EncodePathSegment('.'), 'single dot segment');
  CheckEqualStr('%2E%2E', EncodePathSegment('..'), 'double dot segment');
  CheckEqualStr('...', EncodePathSegment('...'), 'three dots are an ordinary name');
  CheckEqualStr('a.b', EncodePathSegment('a.b'), 'dot inside a name');
  CheckEqualStr('.a', EncodePathSegment('.a'), 'leading dot inside a name');
end;

procedure RunClientTests;
begin
  RunTest('retry-after parsing', TestRetryAfterParsing);
  RunTest('client success without retry', TestSuccessNoRetry);
  RunTest('client 429 with Retry-After seconds', Test429RetryAfterSeconds);
  RunTest('client Retry-After HTTP date', TestRetryAfterHttpDate);
  RunTest('client 503 then 200', Test503ThenOk);
  RunTest('client backoff growth and cap', TestBackoffGrowthAndCap);
  RunTest('client jitter bounds', TestJitterBounds);
  RunTest('client POST without key not retried', TestPostWithoutKeyNotRetried);
  RunTest('client POST with key retried, body resent', TestPostWithKeyRetried);
  RunTest('client Retry-After above cap raises', TestRetryAfterAboveCapRaises);
  RunTest('client error without Retry-After', TestRetryAfterAbsentIsMinusOne);
  RunTest('client non-retryable status', TestNonRetryableStatus);
  RunTest('client transport error retried', TestTransportErrorRetried);
  RunTest('client transport error gives up', TestTransportErrorGivesUp);
  RunTest('client POST transport error not retried', TestTransportErrorPostNotRetried);
  RunTest('client attempts never exceed MaxRetries+1', TestAttemptsNeverExceedLimit);
  RunTest('client PrepareRequest hook', TestPrepareRequestHook);
  RunTest('client extra headers override defaults', TestExtraHeadersOverrideDefaults);
  RunTest('client SendJson', TestSendJson);
  RunTest('client options and owned transport', TestOwnedTransportFreed);
  RunTest('query builder', TestQueryBuilder);
  RunTest('query builder string arrays', TestQueryBuilderStringArray);
  RunTest('encode path segment', TestEncodePathSegment);
end;

end.
