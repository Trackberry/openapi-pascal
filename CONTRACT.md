# Runtime contract (internal design note)

The generator (Ruby, `generator/`) emits Pascal that uses only the runtime units in `runtime/`. Both sides follow this contract. Everything must compile unchanged with Free Pascal 3.2.2 and with Delphi 2009 or later.

## Dialect rules (all Pascal in this repo and in generated code)

- Every unit starts with `{$IFDEF FPC}{$MODE DELPHIUNICODE}{$H+}{$ENDIF}`. `string` is `UnicodeString` on both compilers.
- RTL units by short name only: `SysUtils`, `Classes`, `Contnrs`, `Math`, `DateUtils`, `StrUtils`, `Windows` (Windows only). Never `System.SysUtils`, never `System.JSON`, `System.Net.*`, `System.Generics.*`, `System.Hash`, `REST.*`, `Indy` in the core.
- No generics, no anonymous methods, no inline `var`, no `record` methods/operators, no helpers, no attributes, no `for..in` over custom types. Classes, interfaces, `TObjectList` (Contnrs), `TStringList`, dynamic arrays, `Int64`, `Double` are fine.
- Our own units use dotted names (`OpenApi.Json`), which both compilers accept.
- Bytes on the wire are UTF-8. Use `UTF8Encode`/`UTF8Decode` style helpers from `OpenApi.Json` (`StringToUtf8Bytes`, `Utf8BytesToString`), never rely on the default code page.

## runtime/OpenApi.Json.pas

```pascal
type
  TJsonKind = (jkNull, jkBoolean, jkNumber, jkString, jkArray, jkObject);

  TJsonNode = class
  public
    constructor Create(AKind: TJsonKind);
    destructor Destroy; override;          // frees children
    class function Parse(const Text: string): TJsonNode;   // raises EJsonError with position
    function ToJson: string;                // compact, keys in insertion order, \uXXXX for control chars
    property Kind: TJsonKind;
    // scalars
    function AsString: string;              // jkString; raises EJsonError otherwise
    function AsBoolean: Boolean;
    function AsInt64: Int64;                // jkNumber holding an integer
    function AsDouble: Double;              // invariant '.' decimal separator always
    property NumberText: string;            // the number as written, for exact round-trips
    function IsNull: Boolean;
    // arrays
    function Count: Integer;                // array items or object members
    function Items(Index: Integer): TJsonNode;
    function Add(Node: TJsonNode): TJsonNode;           // array append, takes ownership, returns Node
    // objects
    function Names(Index: Integer): string;
    function Find(const Name: string): TJsonNode;       // nil when absent
    function Has(const Name: string): Boolean;
    function Put(const Name: string; Node: TJsonNode): TJsonNode;  // replaces existing, takes ownership
    // constructors for building
    class function NewNull: TJsonNode;
    class function NewBoolean(Value: Boolean): TJsonNode;
    class function NewInt64(Value: Int64): TJsonNode;
    class function NewDouble(Value: Double): TJsonNode;
    class function NewString(const Value: string): TJsonNode;
    class function NewArray: TJsonNode;
    class function NewObject: TJsonNode;
    function Clone: TJsonNode;
  end;

  EJsonError = class(Exception);

function StringToUtf8Bytes(const S: string): TBytes;
function Utf8BytesToString(const B: TBytes): string;
```

`TBytes` is `array of Byte` (declare it in `OpenApi.Json` under `{$IFNDEF ...}` only if the RTL lacks it; both FPC 3.2.2 SysUtils and Delphi 2009 SysUtils have it).

## runtime/OpenApi.Hash.pas

`Sha256(const Data: TBytes): TBytes`, `HmacSha256(const Key, Data: TBytes): TBytes`, `Base64Encode(const Data: TBytes): string`, `Base64Decode(const S: string): TBytes` (raises `EConvertError` on bad input), `ConstantTimeEquals(const A, B: TBytes): Boolean`, `NewUuidV4: string` (lowercase, from a CSPRNG where available: `CryptGenRandom`/`BCryptGenRandom` on Windows, `/dev/urandom` elsewhere).

## runtime/OpenApi.Http.pas

```pascal
type
  THttpHeaders = class   // case-insensitive names, multiple values allowed, insertion order kept
    procedure Add(const Name, Value: string);
    procedure SetValue(const Name, Value: string);   // replaces all
    function Value(const Name: string): string;      // first value or ''
    function Has(const Name: string): Boolean;
    procedure Remove(const Name: string);
    function Count: Integer;
    function Names(I: Integer): string;
    function Values(I: Integer): string;
  end;

  THttpRequest = class
    Method: string;          // 'GET', 'POST', ...
    Url: string;             // absolute
    Headers: THttpHeaders;
    Body: TBytes;            // empty = no body
    TimeoutMs: Integer;
  end;

  THttpResponse = class
    StatusCode: Integer;
    Headers: THttpHeaders;
    Body: TBytes;
    function BodyText: string;   // UTF-8 decode
  end;

  EHttpTransportError = class(Exception);   // connection failure, DNS, TLS, timeout (set IsTimeout)

  THttpTransport = class
    procedure Execute(Request: THttpRequest; Response: THttpResponse); virtual; abstract;
  end;

function DefaultTransport: THttpTransport;   // WinHTTP on Windows, fphttpclient on FPC non-Windows; caller owns it
```

Transports: `runtime/OpenApi.Http.WinHttp.pas` (`TWinHttpTransport`, Windows only, both compilers, raw `winhttp.dll` imports declared by us, TLS via the OS) and `runtime/OpenApi.Http.FpHttp.pas` (`TFpHttpTransport`, `{$IFDEF FPC}` only, `fphttpclient` + `opensslsockets`). A transport never raises for HTTP status codes; only for transport failures.

## runtime/OpenApi.Client.pas

```pascal
type
  TApiClientOptions = class
    BaseUrl: string;                // no trailing slash
    MaxRetries: Integer;            // default 3
    MaxRetryDelayMs: Integer;       // default 30000
    TimeoutMs: Integer;             // default 100000
    UserAgent: string;
  end;

  EApiError = class(Exception)     // any non-2xx after retries
    StatusCode: Integer;
    ResponseBody: string;
    Headers: THttpHeaders;          // owned copy
    RetryAfterMs: Int64;            // -1 when absent
  end;

  TApiClientBase = class
  protected
    // hooks for SDK layers
    procedure PrepareRequest(Request: THttpRequest); virtual;          // add auth, version, idempotency...
    function IsRetryable(Request: THttpRequest; Response: THttpResponse): Boolean; virtual; // default 429/502/503/504
    function CanRetryRequest(Request: THttpRequest): Boolean; virtual; // default: GET/HEAD, or has Idempotency-Key
    function CreateError(Request: THttpRequest; Response: THttpResponse): EApiError; virtual;
    procedure Sleep(Ms: Integer); virtual;                              // replaced in tests
    function Random: Double; virtual;                                   // [0,1), replaced in tests
  public
    constructor Create(Options: TApiClientOptions; Transport: THttpTransport; OwnsTransport: Boolean);
    destructor Destroy; override;
    // used by generated code
    function Send(const Method, PathAndQuery: string; Body: TJsonNode; Extra: THttpHeaders): THttpResponse; // raises EApiError; caller frees result
    function SendJson(const Method, PathAndQuery: string; Body: TJsonNode; Extra: THttpHeaders): TJsonNode;  // parses body; nil for 204/empty
    property Options: TApiClientOptions;
  end;

  TQueryBuilder = class           // used by generated code
    procedure Add(const Name, Value: string);          // percent-encodes (RFC 3986 unreserved kept)
    procedure AddInt64(const Name: string; Value: Int64);
    procedure AddBoolean(const Name: string; Value: Boolean);   // 'true'/'false'
    procedure AddArray(const Name: string; Values: TStrings);   // form, explode=true: name=a&name=b
    function ToString: string; override;                         // '' or '?a=1&b=2'
  end;

function EncodePathSegment(const S: string): string;
```

Retries: exponential backoff with full jitter, `Random * Min(MaxRetryDelayMs, 500 * 2^attempt)`; honour `Retry-After` (seconds or HTTP date); when `Retry-After` exceeds `MaxRetryDelayMs`, stop and raise with `RetryAfterMs` set. Transport errors are retried like 503 when `CanRetryRequest`.

## Generated code (by `generator/`)

Two units per API, names from the `--unit-prefix` option (e.g. `Trackberry`):

- `<Prefix>.Models.pas`: one class per schema `T<Prefix?><SchemaName>` (the class prefix is an option, default `T`). Per property: a private field, a property, `Has<Prop>: Boolean` (present in JSON / set by code), and for nullable properties `<Prop>IsNull: Boolean`. `class function FromJson(Node: TJsonNode): T...; function ToJson: TJsonNode;` Arrays are `T<Item>List = class(TObjectList)` with typed `Items[]`; arrays of scalars are `TStringList` (strings), or dynamic arrays `TInt64Array`/`TDoubleArray`/`TBooleanArray` defined in the runtime unit `OpenApi.Types.pas`. Unknown members are kept in `AdditionalProperties: TJsonNode` so round-trips do not lose data. Enums stay `string` with `const` declarations for the known values. `oneOf`/`anyOf` without a usable discriminator is a raw `TJsonNode` property; with a discriminator, a base class plus one subclass per mapping and a `FromJson` that dispatches. `allOf` is flattened. Dates and date-times stay `string` (ISO 8601) with `OpenApi.Types.ParseIso8601`/`FormatIso8601` helpers.
- `<Prefix>.Api.pas`: one class per tag, `T<Prefix><Tag>Api`, holding a reference to a `TApiClientBase`; one method per operation, named from `operationId` in PascalCase. Required parameters are positional; optional query parameters come in a generated `T<OperationId>Params` class (nil = none). The request body is the model instance (caller keeps ownership). The result is the model instance (caller frees it), or `TJsonNode` when the response schema is not a named/flattenable object, or nothing for 204. A file download returns `TBytes`.

Every generated identifier that collides with a Pascal reserved word or a `TObject` member gets a trailing underscore (`Type_`, `End_`, `ClassName_`); the JSON name is kept in a string constant.
