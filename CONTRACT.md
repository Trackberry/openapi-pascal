# Runtime contract (internal design note)

The generator (Ruby, `generator/`) emits Pascal that uses only the runtime units in `runtime/`. Both sides follow this contract. Everything must compile unchanged with Free Pascal 3.2.2 and with Delphi 2009 or later.

## Dialect rules (all Pascal in this repo and in generated code)

- Every unit starts with `{$IFDEF FPC}{$MODE DELPHIUNICODE}{$H+}{$ENDIF}`. `string` is `UnicodeString` on both compilers.
- RTL units by short name only: `SysUtils`, `Classes`, `Contnrs`, `Math`, `DateUtils`, `StrUtils`, `Windows` (Windows only). Never `System.SysUtils`, never `System.JSON`, `System.Net.*`, `System.Generics.*`, `System.Hash`, `REST.*`, `Indy` in the core.
- No generics, no anonymous methods, no inline `var`, no `record` methods/operators, no helpers, no attributes, no `for..in` over custom types. Classes, interfaces, `TObjectList` (Contnrs), dynamic arrays, `Int64`, `Double` are fine. `TStringList`/`TStrings` only for ASCII data: under Free Pascal they store `AnsiString` and turn every character outside the ANSI code page into `?` (on Linux/macOS without `cwstring` that means all non-ASCII text). User text (JSON member names, header values, query values, string arrays) goes in `string` variables or `TStringArray`.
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
    function NumberText: string;            // the number as written, for exact round-trips (a function; call it without parentheses)
    function IsNull: Boolean;
    // arrays
    function Count: Integer;                // array items or object members
    function Items(Index: Integer): TJsonNode;
    function Add(Node: TJsonNode): TJsonNode;           // array append, takes ownership (also frees Node when raising on a non-array), returns Node
    // objects
    function Names(Index: Integer): string;
    function Find(const Name: string): TJsonNode;       // nil when absent
    function Has(const Name: string): Boolean;
    function Put(const Name: string; Node: TJsonNode): TJsonNode;  // replaces existing, takes ownership (also frees Node when raising on a non-object)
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

function StringArrayToJson(const A: TStringArray): TJsonNode;   // new JSON array of strings, caller owns it
function JsonToStringArray(Node: TJsonNode): TStringArray;      // nil/null -> empty; non-array or non-string item raises EJsonError
```

`TBytes` is `array of Byte` (declare it in `OpenApi.Json` under `{$IFNDEF ...}` only if the RTL lacks it; both FPC 3.2.2 SysUtils and Delphi 2009 SysUtils have it).

## runtime/OpenApi.Hash.pas

`Sha256(const Data: TBytes): TBytes`, `HmacSha256(const Key, Data: TBytes): TBytes`, `Base64Encode(const Data: TBytes): string`, `Base64Decode(const S: string): TBytes` (raises `EConvertError` on bad input), `ConstantTimeEquals(const A, B: TBytes): Boolean`, `NewUuidV4: string` (lowercase, from a CSPRNG where available: `CryptGenRandom`/`BCryptGenRandom` on Windows, `/dev/urandom` elsewhere).

## runtime/OpenApi.Http.pas

```pascal
type
  THttpHeaders = class   // case-insensitive names, multiple values allowed, insertion order kept
    procedure Add(const Name, Value: string);       // raises EArgumentException for CR/LF/NUL in name or value, ':' in a name, or an empty name
    procedure SetValue(const Name, Value: string);   // replaces all; same validation, checked before anything is removed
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

Transports: `runtime/OpenApi.Http.WinHttp.pas` (`TWinHttpTransport`, Windows only, both compilers, raw `winhttp.dll` imports declared by us, TLS via the OS) and `runtime/OpenApi.Http.FpHttp.pas` (`TFpHttpTransport`, `{$IFDEF FPC}` only, `fphttpclient` + `opensslsockets`; it compiles on every FPC target, but `DefaultTransport` picks it only on non-Windows, where WinHTTP is the default). A transport never raises for HTTP status codes; only for transport failures.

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
    procedure AddArray(const Name: string; const Values: TStringArray);  // form, explode=true: name=a&name=b
    procedure AddArray(const Name: string; Values: TStrings);            // same; ASCII text only (AnsiString under FPC); a literal nil is ambiguous, cast it
    function ToString: string; override;                         // '' or '?a=1&b=2' (AnsiString on FPC, see below)
  end;

function EncodePathSegment(const S: string): string;
```

Retries: exponential backoff with full jitter, `Random * Min(MaxRetryDelayMs, 500 * 2^attempt)`; honour `Retry-After` (seconds or HTTP date); when `Retry-After` exceeds `MaxRetryDelayMs`, stop and raise with `RetryAfterMs` set. Transport errors are retried like 503 when `CanRetryRequest`.

## Generated code (by `generator/`)

Two units per API, names from the `--unit-prefix` option (e.g. `Trackberry`):

- `<Prefix>.Models.pas`: one class per schema `T<Prefix?><SchemaName>` (the class prefix is an option, default `T`). Per property: a private field, a property, `Has<Prop>: Boolean` (present in JSON / set by code), and for nullable properties `<Prop>IsNull: Boolean`. `class function FromJson(Node: TJsonNode): T...; function ToJson: TJsonNode;` Arrays are `T<Item>List = class(TObjectList)` with typed `Items[]`; arrays of scalars are dynamic arrays `TStringArray`/`TInt64Array`/`TDoubleArray`/`TBooleanArray` defined in the runtime unit `OpenApi.Types.pas` (`TStringArray = array of string`, UnicodeString; convert with `StringArrayToJson`/`JsonToStringArray` from `OpenApi.Json`, pass to `TQueryBuilder.AddArray`). Put `OpenApi.Types` last in a `uses` clause: FPC 3.2.2's `Classes` also declares a `TStringArray`, which is a different type, and the later unit in the `uses` clause wins. Unknown members are kept in `AdditionalProperties: TJsonNode` so round-trips do not lose data. Enums stay `string` with `const` declarations for the known values. `oneOf`/`anyOf` without a usable discriminator is a raw `TJsonNode` property; with a discriminator, a base class plus one subclass per mapping and a `FromJson` that dispatches. `allOf` is flattened, except under a schema with a `discriminator`: schemas that list it (directly or through other such schemas) become subclasses chained level by level, and each class with descendants dispatches over its own subtree. Limitation: a schema whose allOf lists two classes of such a tree (`allOf: [Base, Mid]`) derives from the first one reached, here `TBase`. Dates and date-times stay `string` (ISO 8601) with `OpenApi.Types.ParseIso8601`/`FormatIso8601` helpers.
- `<Prefix>.Api.pas`: one class per tag, `T<Prefix><Tag>Api`, holding a reference to a `TApiClientBase`; one method per operation, named from `operationId` in PascalCase. Required parameters are positional; optional query parameters come in a generated `T<OperationId>Params` class (nil = none). The request body is the model instance (caller keeps ownership). The result is the model instance (caller frees it), or `TJsonNode` when the response schema is not a named/flattenable object, or nothing for 204. A file download returns `TBytes`.

Every generated identifier that collides with a Pascal reserved word or a `TObject` member gets a trailing underscore (`Type_`, `End_`, `ClassName_`); the JSON name is kept in a string constant.

## Runtime as built (deviations and additions)

- `OpenApi.Types` (new, listed in the generated-code section above) holds `TStringArray`, `TInt64Array`, `TDoubleArray`, `TBooleanArray`, `ParseIso8601`/`TryParseIso8601`/`FormatIso8601`, `InvariantFormatSettings`, `FormatDoubleInvariant`, `TryStrToDoubleInvariant`, `StrToDoubleInvariant` and `UtcNow`. `OpenApi.Json` uses it. ISO 8601: no zone means UTC, date-only is midnight UTC, digits beyond milliseconds are truncated, `FormatIso8601` writes `.fff` only when the milliseconds are non-zero. Dates before 1899-12-30 with a time of day hit the usual TDateTime negative-value quirk; date-only values are fine.
- `TQueryBuilder.ToString` returns `AnsiString` under FPC 3.2.2 (that is the signature of `TObject.ToString` there, so `string` does not override); it is pure ASCII, assign it to a `string` freely.
- JSON: `Items(I)` also works on objects (value at position I). Duplicate member names: the last value wins and keeps the first position. A lone or mismatched surrogate in a `\u` escape is a parse error. `StringToUtf8Bytes` writes U+FFFD for a lone surrogate; `Utf8BytesToString` skips a leading BOM and turns invalid sequences (overlong forms, encoded surrogates, truncation) into U+FFFD. Parse errors read `JSON parse error at position N (line L, column C): ...`; nesting deeper than 512 is `maximum nesting depth of 512 exceeded`. Output escapes only `"`, `\` and control characters (as `\u00XX`); everything else, including non-BMP characters, is written as is. `NewDouble` writes the shortest text that reads back exactly and rejects NaN/Infinity with `EJsonError`. Negative zero is written as `-0`.
- Http: `THttpHeaders` also has `Clear` and `Assign(Source)`; `EHttpTransportError.CreateTransport(Msg, IsTimeout)` is the constructor to use. `AsciiLowerCase` is exported. Transports do not follow redirects (a 3xx comes back as a response and `TApiClientBase` raises `EApiError` for it). `TWinHttpTransport` joins repeated request header names with `, `.
- Client: `UtcNow: TDateTime; virtual` is a protected hook next to `Sleep`/`Random` so Retry-After dates can be tested; `ParseRetryAfterMs(Value, Now)` and `EApiError.CreateApi(...)` are public. `PrepareRequest` runs once per `Send`, after the default headers and the `Extra` headers (an `Extra` name replaces the default of that name), and before `CanRetryRequest`, so a hook that adds `Idempotency-Key` makes a POST retryable and the same key is sent on every attempt. `RetryAfterMs` on `EApiError` is filled whenever the response has a parseable `Retry-After`. A `Retry-After` equal to `MaxRetryDelayMs` is honoured; only a larger one stops the retries. Non-retryable failures (and exhausted retries) raise `EApiError` for any status outside 200-299. The retry delay is `Retry-After` when present, else full jitter.
- Floats: `OpenApi.Types` converts Double text through the C runtime on every platform and compiler (`strtod` to read, `%.{n}e` formatting with the smallest n in 0..16 that reads back exactly), because FPC 3.2.2 and Delphi on Win64 do not round Double text correctly. Windows binds `strtod`/`sprintf` from `msvcrt.dll` (the Double goes to `sprintf` as its Int64 bit pattern, which avoids `varargs`); other targets bind libc `strtod`/`snprintf` (FPC: `external 'c'` plus `{$LINKLIB c}`, `snprintf` declared `cdecl; varargs`). `TryStrToDoubleInvariant` accepts only JSON number grammar and rejects values beyond the Double range. Tests build exact doubles with `StrToDoubleInvariant`, not Pascal literals, since the compilers' own literal readers have the same rounding problem.
- Source files are pure ASCII (FPC on Linux does not assume UTF-8 source); write non-ASCII characters as `#$00E9` and surrogate pairs as `#$D83D#$DE00`. `scripts/test.sh` fails when `runtime/` or `tests/` contains a non-ASCII byte.
- TLS (`TFpHttpTransport`, non-Windows): certificates and host names are verified with OpenSSL against the system CA store, or `CaFile`/`CaPath` when set. FPC 3.2.2's `fphttpclient` verifies nothing, so the transport supplies its own `OnGetSocketHandler` handler (a `TOpenSSLSocketHandler` subclass) that sets peer verification, the expected host name/IP (`X509_VERIFY_PARAM_set1_host`/`set1_ip_asc`, loaded with `GetProcAddress`) and checks `SSL_get_verify_result` after the handshake. It fails closed: a failed setup or verification raises `EHttpTransportError` and never falls back to an unverified connection. `InsecureSkipVerify` (default `False`) is the explicit opt-out for tests. On non-Windows targets the transport also patches FPC's `openssl` unit before first use, under a critical section (`DLLVersions` gets `.3`; on macOS `DLLSSLName`/`DLLUtilName` point into the Homebrew/MacPorts lib directory, or `OpenSslLibDir`), because FPC 3.2.2 only probes OpenSSL <= 1.1 names. `DLLVersions` exists only in that non-Windows branch of FPC's `openssl.pas`, so the patching is wrapped in the same condition FPC uses (`{$IF NOT DEFINED(WINDOWS) AND NOT DEFINED(OS2)}`, via the unit-local symbol `OPENAPI_PATCH_SSL_NAMES`). On Windows FPC 3.2.2 tries `ssleay32.dll`, `libssl32.dll` and `libssl-1_1[-x64].dll` (utility library `libeay32.dll`, `libcrypto-1_1[-x64].dll`) and has no OpenSSL 3 names: a Windows program that uses `TFpHttpTransport` ships OpenSSL 1.1 DLLs or sets `DLLSSLName`/`DLLUtilName` (unit `openssl`) to the OpenSSL 3 names before the first request (see README). CI compiles a program that uses the unit on windows-latest, compile only. `CaFile`/`CaPath`: the one that is empty is passed to OpenSSL as nil, since OpenSSL 3 rejects an empty string. Env-gated tests: `OPENAPI_PASCAL_TLS_TESTS=1` (badssl.com), run in CI on Linux and Windows through `DefaultTransport`.
- Strings: nothing that carries user text is stored in a `TStringList`. `TJsonNode` keeps member names and `THttpHeaders` keeps names and values in dynamic arrays of `string` (growth by doubling; lookups stay linear). `scripts/test.sh` runs the suite a second time with `OPENAPI_PASCAL_TEST_CP=1252` (the test program sets `DefaultSystemCodePage := 1252`) to simulate Windows.
- Header injection: `THttpHeaders.Add`/`SetValue` raise `EArgumentException` for CR, LF or NUL in a name or value, for `:` in a name and for an empty name. Transports can therefore write header lines without further escaping.
- `TQueryBuilder.AddArray(Name, TStringArray)` is the primary overload; `EncodePathSegment` turns a segment that is exactly `.` or `..` into `%2E` / `%2E%2E` (dot segments get resolved by servers and proxies); anything longer or containing other characters is unchanged.
- `TApiClientBase.Send` sets `Accept: application/json` only when `Extra` has no `Accept` (generated code passes the right one for binary or text results). `Content-Type` and `User-Agent` keep the rule that an `Extra` name replaces the default.
- ISO 8601: an offset needs two minute digits after a colon (`+01:` is rejected; `+01`, `+0100`, `+01:00` are fine); a leap second (`:60`) is accepted and clamped to `:59.999`. `UtcNow` on Windows builds the value with `EncodeDate`/`EncodeTime` from `Windows.TSystemTime` (FPC's `SysUtils` has a different `TSystemTime`).
- WinHTTP: the session uses automatic proxy detection (`WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY`, falling back to the default proxy when the system rejects it with `ERROR_INVALID_PARAMETER`, i.e. before Windows 8.1) and enables TLS 1.2 and 1.3 (`WINHTTP_OPTION_SECURE_PROTOCOLS`; TLS 1.2 only if the system rejects the 1.3 bit). `TWinHttpTransport.ProxyUrl` (`host:port` or `http://host:port`, default empty) selects a named proxy instead. Server certificates are verified by the OS.
- Tests build with heaptrc (`-gh`); `scripts/test.sh` fails when heaptrc reports unfreed blocks. The test program ends with `ExitCode := ...` instead of `Halt`, because FPC's `Halt` leaves one heap block behind once the code page was changed at run time.
