{$IFDEF FPC}{$MODE DELPHIUNICODE}{$H+}{$ENDIF}
{$Q-}{$R-}
unit OpenApi.Http.WinHttp;

{ Windows transport on top of winhttp.dll (HTTPS through the operating system,
  no OpenSSL). Redirects are not followed. The request body is sent in one
  piece; the response body is read completely into memory. }

{$IFNDEF MSWINDOWS}
  {$MESSAGE ERROR 'OpenApi.Http.WinHttp is for Windows only'}
{$ENDIF}

interface

uses
  Windows, SysUtils, Classes, OpenApi.Http;

type
  TWinHttpTransport = class(THttpTransport)
  private
    FSession: Pointer;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Execute(Request: THttpRequest; Response: THttpResponse); override;
  end;

implementation

uses
  OpenApi.Json;

const
  WINHTTP_ACCESS_TYPE_DEFAULT_PROXY = 0;
  WINHTTP_FLAG_SECURE = $00800000;
  WINHTTP_ADDREQ_FLAG_ADD = $20000000;
  WINHTTP_ADDREQ_FLAG_REPLACE = $80000000;
  WINHTTP_QUERY_STATUS_CODE = 19;
  WINHTTP_QUERY_RAW_HEADERS_CRLF = 22;
  WINHTTP_QUERY_FLAG_NUMBER = $20000000;
  WINHTTP_OPTION_REDIRECT_POLICY = 88;
  WINHTTP_OPTION_REDIRECT_POLICY_NEVER = 0;
  ERROR_WINHTTP_TIMEOUT = 12002;
  ERROR_INSUFFICIENT_BUFFER_CODE = 122;
  INTERNET_DEFAULT_HTTP_PORT = 80;
  INTERNET_DEFAULT_HTTPS_PORT = 443;

function WinHttpOpen(pwszUserAgent: PWideChar; dwAccessType: Cardinal;
  pwszProxyName, pwszProxyBypass: PWideChar; dwFlags: Cardinal): Pointer;
  stdcall; external 'winhttp.dll' name 'WinHttpOpen';
function WinHttpConnect(hSession: Pointer; pswzServerName: PWideChar;
  nServerPort: Word; dwReserved: Cardinal): Pointer;
  stdcall; external 'winhttp.dll' name 'WinHttpConnect';
function WinHttpOpenRequest(hConnect: Pointer; pwszVerb, pwszObjectName, pwszVersion,
  pwszReferrer: PWideChar; ppwszAcceptTypes: Pointer; dwFlags: Cardinal): Pointer;
  stdcall; external 'winhttp.dll' name 'WinHttpOpenRequest';
function WinHttpAddRequestHeaders(hRequest: Pointer; pwszHeaders: PWideChar;
  dwHeadersLength: Cardinal; dwModifiers: Cardinal): LongBool;
  stdcall; external 'winhttp.dll' name 'WinHttpAddRequestHeaders';
function WinHttpSendRequest(hRequest: Pointer; pwszHeaders: PWideChar;
  dwHeadersLength: Cardinal; lpOptional: Pointer; dwOptionalLength: Cardinal;
  dwTotalLength: Cardinal; dwContext: NativeUInt): LongBool;
  stdcall; external 'winhttp.dll' name 'WinHttpSendRequest';
function WinHttpReceiveResponse(hRequest: Pointer; lpReserved: Pointer): LongBool;
  stdcall; external 'winhttp.dll' name 'WinHttpReceiveResponse';
function WinHttpQueryHeaders(hRequest: Pointer; dwInfoLevel: Cardinal;
  pwszName: PWideChar; lpBuffer: Pointer; var lpdwBufferLength: Cardinal;
  lpdwIndex: Pointer): LongBool;
  stdcall; external 'winhttp.dll' name 'WinHttpQueryHeaders';
function WinHttpQueryDataAvailable(hRequest: Pointer;
  var lpdwNumberOfBytesAvailable: Cardinal): LongBool;
  stdcall; external 'winhttp.dll' name 'WinHttpQueryDataAvailable';
function WinHttpReadData(hRequest: Pointer; lpBuffer: Pointer;
  dwNumberOfBytesToRead: Cardinal; var lpdwNumberOfBytesRead: Cardinal): LongBool;
  stdcall; external 'winhttp.dll' name 'WinHttpReadData';
function WinHttpSetTimeouts(hInternet: Pointer; nResolveTimeout, nConnectTimeout,
  nSendTimeout, nReceiveTimeout: Integer): LongBool;
  stdcall; external 'winhttp.dll' name 'WinHttpSetTimeouts';
function WinHttpSetOption(hInternet: Pointer; dwOption: Cardinal;
  lpBuffer: Pointer; dwBufferLength: Cardinal): LongBool;
  stdcall; external 'winhttp.dll' name 'WinHttpSetOption';
function WinHttpCloseHandle(hInternet: Pointer): LongBool;
  stdcall; external 'winhttp.dll' name 'WinHttpCloseHandle';

procedure RaiseLastWinHttpError(const What: string);
var
  Code: Cardinal;
begin
  Code := GetLastError;
  raise EHttpTransportError.CreateTransport(
    Format('WinHTTP %s failed (error %d)', [What, Code]), Code = ERROR_WINHTTP_TIMEOUT);
end;

{ Splits an absolute http(s) URL into host, port, path (with query) and scheme. }
procedure SplitUrl(const Url: string; out Secure: Boolean; out Host: string;
  out Port: Integer; out PathAndQuery: string);
var
  Rest, HostPort: string;
  P, Q: Integer;
begin
  if Copy(Url, 1, 8) = 'https://' then
  begin
    Secure := True;
    Rest := Copy(Url, 9, MaxInt);
    Port := INTERNET_DEFAULT_HTTPS_PORT;
  end
  else if Copy(Url, 1, 7) = 'http://' then
  begin
    Secure := False;
    Rest := Copy(Url, 8, MaxInt);
    Port := INTERNET_DEFAULT_HTTP_PORT;
  end
  else
    raise EHttpTransportError.CreateTransport('Unsupported URL (need http:// or https://): ' + Url, False);
  P := Pos('#', Rest);
  if P > 0 then
    Rest := Copy(Rest, 1, P - 1);
  P := 1;
  while (P <= Length(Rest)) and (Rest[P] <> '/') and (Rest[P] <> '?') do
    Inc(P);
  HostPort := Copy(Rest, 1, P - 1);
  PathAndQuery := Copy(Rest, P, MaxInt);
  if (PathAndQuery = '') or (PathAndQuery[1] = '?') then
    PathAndQuery := '/' + PathAndQuery;
  Q := Pos('@', HostPort);
  if Q > 0 then
    HostPort := Copy(HostPort, Q + 1, MaxInt);
  if (HostPort <> '') and (HostPort[1] = '[') then
  begin
    Q := Pos(']', HostPort);
    if Q = 0 then
      raise EHttpTransportError.CreateTransport('Invalid URL host: ' + Url, False);
    Host := Copy(HostPort, 2, Q - 2);
    if Copy(HostPort, Q + 1, 1) = ':' then
      Port := StrToIntDef(Copy(HostPort, Q + 2, MaxInt), Port);
  end
  else
  begin
    Q := Pos(':', HostPort);
    if Q > 0 then
    begin
      Host := Copy(HostPort, 1, Q - 1);
      Port := StrToIntDef(Copy(HostPort, Q + 1, MaxInt), Port);
    end
    else
      Host := HostPort;
  end;
  if Host = '' then
    raise EHttpTransportError.CreateTransport('Invalid URL host: ' + Url, False);
end;

constructor TWinHttpTransport.Create;
begin
  inherited Create;
  FSession := nil;
end;

destructor TWinHttpTransport.Destroy;
begin
  if FSession <> nil then
    WinHttpCloseHandle(FSession);
  inherited Destroy;
end;

procedure TWinHttpTransport.Execute(Request: THttpRequest; Response: THttpResponse);
var
  Connect, Req: Pointer;
  Secure: Boolean;
  Host, PathAndQuery, Line, Raw, HeaderLine, Name, Combined: string;
  Port, I, J, P: Integer;
  Flags: Cardinal;
  Status, StatusSize, Size, Avail, Got: Cardinal;
  Policy: Cardinal;
  BodyLen, BodyCap: Integer;
  Written: TStringList;
  Buf: array of WideChar;
  Lines: TStringList;
begin
  SplitUrl(Request.Url, Secure, Host, Port, PathAndQuery);
  if FSession = nil then
  begin
    FSession := WinHttpOpen(nil, WINHTTP_ACCESS_TYPE_DEFAULT_PROXY, nil, nil, 0);
    if FSession = nil then
      RaiseLastWinHttpError('WinHttpOpen');
  end;
  Connect := nil;
  Req := nil;
  try
    Connect := WinHttpConnect(FSession, PWideChar(Host), Port, 0);
    if Connect = nil then
      RaiseLastWinHttpError('WinHttpConnect');
    Flags := 0;
    if Secure then
      Flags := WINHTTP_FLAG_SECURE;
    Req := WinHttpOpenRequest(Connect, PWideChar(UpperCase(Request.Method)),
      PWideChar(PathAndQuery), nil, nil, nil, Flags);
    if Req = nil then
      RaiseLastWinHttpError('WinHttpOpenRequest');
    Policy := WINHTTP_OPTION_REDIRECT_POLICY_NEVER;
    WinHttpSetOption(Req, WINHTTP_OPTION_REDIRECT_POLICY, @Policy, SizeOf(Policy));
    if Request.TimeoutMs > 0 then
      WinHttpSetTimeouts(Req, Request.TimeoutMs, Request.TimeoutMs,
        Request.TimeoutMs, Request.TimeoutMs);

    // One header line per distinct name; repeated names are joined with ", ".
    Written := TStringList.Create;
    try
      for I := 0 to Request.Headers.Count - 1 do
      begin
        Name := AsciiLowerCase(Request.Headers.Names(I));
        if Written.IndexOf(Name) >= 0 then
          Continue;
        Written.Add(Name);
        Combined := Request.Headers.Values(I);
        for J := I + 1 to Request.Headers.Count - 1 do
          if AsciiLowerCase(Request.Headers.Names(J)) = Name then
            Combined := Combined + ', ' + Request.Headers.Values(J);
        Line := Request.Headers.Names(I) + ': ' + Combined;
        if not WinHttpAddRequestHeaders(Req, PWideChar(Line), $FFFFFFFF,
          WINHTTP_ADDREQ_FLAG_ADD or WINHTTP_ADDREQ_FLAG_REPLACE) then
          RaiseLastWinHttpError('WinHttpAddRequestHeaders');
      end;
    finally
      Written.Free;
    end;

    if Length(Request.Body) > 0 then
    begin
      if not WinHttpSendRequest(Req, nil, 0, @Request.Body[0], Length(Request.Body),
        Length(Request.Body), 0) then
        RaiseLastWinHttpError('WinHttpSendRequest');
    end
    else if not WinHttpSendRequest(Req, nil, 0, nil, 0, 0, 0) then
      RaiseLastWinHttpError('WinHttpSendRequest');

    if not WinHttpReceiveResponse(Req, nil) then
      RaiseLastWinHttpError('WinHttpReceiveResponse');

    Status := 0;
    StatusSize := SizeOf(Status);
    if not WinHttpQueryHeaders(Req, WINHTTP_QUERY_STATUS_CODE or WINHTTP_QUERY_FLAG_NUMBER,
      nil, @Status, StatusSize, nil) then
      RaiseLastWinHttpError('WinHttpQueryHeaders(status)');
    Response.StatusCode := Status;

    // raw headers: status line, then "Name: Value" lines separated by CRLF
    Size := 0;
    WinHttpQueryHeaders(Req, WINHTTP_QUERY_RAW_HEADERS_CRLF, nil, nil, Size, nil);
    if (GetLastError = ERROR_INSUFFICIENT_BUFFER_CODE) and (Size > 0) then
    begin
      SetLength(Buf, Size div SizeOf(WideChar) + 1);
      FillChar(Buf[0], Length(Buf) * SizeOf(WideChar), 0);
      if WinHttpQueryHeaders(Req, WINHTTP_QUERY_RAW_HEADERS_CRLF, nil, @Buf[0], Size, nil) then
      begin
        Raw := PWideChar(@Buf[0]);
        Response.Headers.Clear;
        Lines := TStringList.Create;
        try
          Lines.Text := Raw;
          for I := 1 to Lines.Count - 1 do
          begin
            HeaderLine := Lines[I];
            P := Pos(':', HeaderLine);
            if (P > 1) and (HeaderLine[1] <> ' ') and (HeaderLine[1] <> #9) then
              Response.Headers.Add(Trim(Copy(HeaderLine, 1, P - 1)),
                Trim(Copy(HeaderLine, P + 1, MaxInt)));
          end;
        finally
          Lines.Free;
        end;
      end;
    end;

    BodyLen := 0;
    BodyCap := 0;
    Response.Body := nil;
    repeat
      Avail := 0;
      if not WinHttpQueryDataAvailable(Req, Avail) then
        RaiseLastWinHttpError('WinHttpQueryDataAvailable');
      if Avail = 0 then
        Break;
      if BodyLen + Integer(Avail) > BodyCap then
      begin
        BodyCap := (BodyLen + Integer(Avail)) * 2;
        SetLength(Response.Body, BodyCap);
      end;
      Got := 0;
      if not WinHttpReadData(Req, @Response.Body[BodyLen], Avail, Got) then
        RaiseLastWinHttpError('WinHttpReadData');
      Inc(BodyLen, Got);
    until False;
    SetLength(Response.Body, BodyLen);
  finally
    if Req <> nil then
      WinHttpCloseHandle(Req);
    if Connect <> nil then
      WinHttpCloseHandle(Connect);
  end;
end;

end.
