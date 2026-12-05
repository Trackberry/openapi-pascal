{$IFDEF FPC}{$MODE DELPHIUNICODE}{$H+}{$ENDIF}
{$Q-}{$R-}
unit OpenApi.Http;

{ HTTP message types and the transport abstraction. }

interface

uses
  SysUtils, Classes, OpenApi.Json;

type
  { Case-insensitive (ASCII) header names, several values per name allowed,
    insertion order kept. }
  THttpHeaders = class
  private
    FNames: TStringList;
    FValues: TStringList;
    function IndexOfFirst(const Name: string): Integer;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Add(const Name, Value: string);
    procedure SetValue(const Name, Value: string);
    function Value(const Name: string): string;
    function Has(const Name: string): Boolean;
    procedure Remove(const Name: string);
    function Count: Integer;
    function Names(I: Integer): string;
    function Values(I: Integer): string;
    procedure Clear;
    procedure Assign(Source: THttpHeaders);
  end;

  THttpRequest = class
  public
    Method: string;
    Url: string;
    Headers: THttpHeaders;
    Body: TBytes;
    TimeoutMs: Integer;
    constructor Create;
    destructor Destroy; override;
  end;

  THttpResponse = class
  public
    StatusCode: Integer;
    Headers: THttpHeaders;
    Body: TBytes;
    constructor Create;
    destructor Destroy; override;
    function BodyText: string;
  end;

  EHttpTransportError = class(Exception)
  public
    IsTimeout: Boolean;
    constructor CreateTransport(const Msg: string; AIsTimeout: Boolean);
  end;

  THttpTransport = class
  public
    { Fills Response (status, headers, body). Never raises for HTTP status
      codes, only EHttpTransportError for connection, DNS, TLS or timeout
      failures. }
    procedure Execute(Request: THttpRequest; Response: THttpResponse); virtual; abstract;
  end;

{ WinHTTP on Windows, fphttpclient on Free Pascal elsewhere; the caller owns the
  result. Raises Exception when the platform has no built-in transport. }
function DefaultTransport: THttpTransport;

{ ASCII-only lower-casing (locale independent), used for header names. }
function AsciiLowerCase(const S: string): string;

implementation

uses
{$IFDEF MSWINDOWS}
  OpenApi.Http.WinHttp;
{$ELSE}
{$IFDEF FPC}
  OpenApi.Http.FpHttp;
{$ELSE}
  OpenApi.Types;
{$ENDIF}
{$ENDIF}

function AsciiLowerCase(const S: string): string;
var
  I: Integer;
begin
  Result := S;
  for I := 1 to Length(Result) do
    if (Result[I] >= 'A') and (Result[I] <= 'Z') then
      Result[I] := Char(Ord(Result[I]) + 32);
end;

{ THttpHeaders }

constructor THttpHeaders.Create;
begin
  inherited Create;
  FNames := TStringList.Create;
  FValues := TStringList.Create;
end;

destructor THttpHeaders.Destroy;
begin
  FNames.Free;
  FValues.Free;
  inherited Destroy;
end;

function THttpHeaders.IndexOfFirst(const Name: string): Integer;
var
  I: Integer;
  L: string;
begin
  L := AsciiLowerCase(Name);
  for I := 0 to FNames.Count - 1 do
    if AsciiLowerCase(FNames[I]) = L then
    begin
      Result := I;
      Exit;
    end;
  Result := -1;
end;

procedure THttpHeaders.Add(const Name, Value: string);
begin
  FNames.Add(Name);
  FValues.Add(Value);
end;

procedure THttpHeaders.SetValue(const Name, Value: string);
begin
  Remove(Name);
  Add(Name, Value);
end;

function THttpHeaders.Value(const Name: string): string;
var
  I: Integer;
begin
  I := IndexOfFirst(Name);
  if I < 0 then
    Result := ''
  else
    Result := FValues[I];
end;

function THttpHeaders.Has(const Name: string): Boolean;
begin
  Result := IndexOfFirst(Name) >= 0;
end;

procedure THttpHeaders.Remove(const Name: string);
var
  I: Integer;
  L: string;
begin
  L := AsciiLowerCase(Name);
  for I := FNames.Count - 1 downto 0 do
    if AsciiLowerCase(FNames[I]) = L then
    begin
      FNames.Delete(I);
      FValues.Delete(I);
    end;
end;

function THttpHeaders.Count: Integer;
begin
  Result := FNames.Count;
end;

function THttpHeaders.Names(I: Integer): string;
begin
  Result := FNames[I];
end;

function THttpHeaders.Values(I: Integer): string;
begin
  Result := FValues[I];
end;

procedure THttpHeaders.Clear;
begin
  FNames.Clear;
  FValues.Clear;
end;

procedure THttpHeaders.Assign(Source: THttpHeaders);
var
  I: Integer;
begin
  Clear;
  for I := 0 to Source.Count - 1 do
    Add(Source.Names(I), Source.Values(I));
end;

{ THttpRequest / THttpResponse }

constructor THttpRequest.Create;
begin
  inherited Create;
  Headers := THttpHeaders.Create;
  TimeoutMs := 100000;
end;

destructor THttpRequest.Destroy;
begin
  Headers.Free;
  inherited Destroy;
end;

constructor THttpResponse.Create;
begin
  inherited Create;
  Headers := THttpHeaders.Create;
end;

destructor THttpResponse.Destroy;
begin
  Headers.Free;
  inherited Destroy;
end;

function THttpResponse.BodyText: string;
begin
  Result := Utf8BytesToString(Body);
end;

constructor EHttpTransportError.CreateTransport(const Msg: string; AIsTimeout: Boolean);
begin
  inherited Create(Msg);
  IsTimeout := AIsTimeout;
end;

function DefaultTransport: THttpTransport;
begin
{$IFDEF MSWINDOWS}
  Result := TWinHttpTransport.Create;
{$ELSE}
{$IFDEF FPC}
  Result := TFpHttpTransport.Create;
{$ELSE}
  raise Exception.Create('No built-in HTTP transport for this platform; pass your own THttpTransport');
  Result := nil;
{$ENDIF}
{$ENDIF}
end;

end.
