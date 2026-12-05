{$IFDEF FPC}{$MODE DELPHIUNICODE}{$H+}{$ENDIF}
{$Q-}{$R-}
unit OpenApi.Http.FpHttp;

{ Free Pascal transport on top of fphttpclient (HTTPS through opensslsockets,
  which needs the OpenSSL libraries at run time). Redirects are not followed. }

{$IFNDEF FPC}
  {$MESSAGE ERROR 'OpenApi.Http.FpHttp is for Free Pascal only'}
{$ENDIF}

interface

uses
  SysUtils, Classes, OpenApi.Http;

type
  TFpHttpTransport = class(THttpTransport)
  public
    procedure Execute(Request: THttpRequest; Response: THttpResponse); override;
  end;

implementation

uses
  fphttpclient, opensslsockets, OpenApi.Json;

{ fphttpclient works with AnsiString; carry exact UTF-8 bytes through it so the
  result does not depend on the system code page. }
function ToWire(const S: string): AnsiString;
var
  B: TBytes;
begin
  B := StringToUtf8Bytes(S);
  SetLength(Result, Length(B));
  if Length(B) > 0 then
    Move(B[0], Result[1], Length(B));
end;

function FromWire(const S: AnsiString): string;
var
  B: TBytes;
begin
  SetLength(B, Length(S));
  if Length(S) > 0 then
    Move(S[1], B[0], Length(S));
  Result := Utf8BytesToString(B);
end;

procedure TFpHttpTransport.Execute(Request: THttpRequest; Response: THttpResponse);
var
  Client: TFPHTTPClient;
  ReqBody: TBytesStream;
  RespBody: TBytesStream;
  I, P: Integer;
  Line, Msg, LowMsg: string;
begin
  Client := TFPHTTPClient.Create(nil);
  RespBody := TBytesStream.Create;
  ReqBody := nil;
  try
    try
      Client.AllowRedirect := False;
      Client.KeepConnection := False;
      if Request.TimeoutMs > 0 then
      begin
        Client.ConnectTimeout := Request.TimeoutMs;
        Client.IOTimeout := Request.TimeoutMs;
      end;
      for I := 0 to Request.Headers.Count - 1 do
        Client.RequestHeaders.Add(ToWire(Request.Headers.Names(I) + ': ' + Request.Headers.Values(I)));
      if Length(Request.Body) > 0 then
      begin
        ReqBody := TBytesStream.Create(Request.Body);
        Client.RequestBody := ReqBody;
      end;
      Client.HTTPMethod(ToWire(Request.Method), ToWire(Request.Url), RespBody, []);
      Response.StatusCode := Client.ResponseStatusCode;
      Response.Headers.Clear;
      // the first line is the status line
      for I := 1 to Client.ResponseHeaders.Count - 1 do
      begin
        Line := FromWire(Client.ResponseHeaders[I]);
        P := Pos(':', Line);
        if (P > 1) and (Line[1] <> ' ') and (Line[1] <> #9) then
          Response.Headers.Add(Trim(Copy(Line, 1, P - 1)), Trim(Copy(Line, P + 1, MaxInt)));
      end;
      Response.Body := Copy(RespBody.Bytes, 0, RespBody.Size);
    except
      on E: EHttpTransportError do
        raise;
      on E: EAbort do
        raise;
      on E: Exception do
      begin
        Msg := E.Message;
        LowMsg := LowerCase(Msg);
        raise EHttpTransportError.CreateTransport(E.ClassName + ': ' + Msg,
          (Pos('timed out', LowMsg) > 0) or (Pos('timeout', LowMsg) > 0));
      end;
    end;
  finally
    Client.RequestBody := nil;
    ReqBody.Free;
    RespBody.Free;
    Client.Free;
  end;
end;

end.
