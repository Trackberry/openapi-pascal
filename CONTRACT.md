# Runtime contract (internal design note)

The generator (Ruby, `generator/`) emits Pascal that uses only the runtime units in `runtime/`. Both sides follow this contract. Everything must compile unchanged with Free Pascal 3.2.2 and with Delphi 10 Seattle or later. FPC 3.2.2 is the only compiler CI has; what is said about Delphi follows its documentation and has not been compiled.

## Dialect rules (all Pascal in this repo and in generated code)

- Every unit starts with `{$IFDEF FPC}{$MODE DELPHIUNICODE}{$H+}{$ENDIF}`. `string` is `UnicodeString` on both compilers.
- Baseline: Delphi 10 Seattle and later, Free Pascal 3.2.2. Generics (`TArray<T>`, `TObjectList<T>`) are fine. Still not allowed: anonymous methods, inline `var`, custom managed records, record methods/operators, attributes, helpers, `for..in` over custom types.
- RTL units get their scoped name on Delphi and their short name on FPC, in a conditional uses clause: `{$IFDEF FPC} SysUtils, {$ELSE} System.SysUtils, {$ENDIF}` (`Classes`, `Generics.Collections`, `Math`, `DateUtils`, `StrUtils` likewise; `Windows` is `Winapi.Windows`). The core never uses `System.JSON`, `System.Net.*`, `System.Hash`, `REST.*`, `Indy`.
- FPC treats `Exception.Create`, `Format`, `IntToStr` and `StrToInt` as `AnsiString` even in Delphi mode. The runtime goes through `OpenApi.Types` (`ErrorText`, `ErrorMessage`, `Int64ToText`, ...) so no implicit string conversion remains.
- `TStringList`/`TStrings` only for ASCII data: under Free Pascal they store `AnsiString` and turn every character outside the ANSI code page into `?`. User text goes in `string` variables or `TArray<string>`.
- Zero warnings and zero hints under `fpc -MDELPHIUNICODE -Sh -vewnh` in the runtime, the tests and the generated units. `scripts/check-fpc-output.sh` and `generator/test/fpc_output.rb` fail on any `Warning:`, `Hint:`, `Error:` or `Fatal:` line (compiler notes about inlining in the RTL's generics are not enforced). Fix the code; a targeted `{$HINTS OFF}` needs a comment saying why.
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

function StringArrayToJson(const A: TArray<string>): TJsonNode;   // new JSON array of strings, caller owns it
function JsonToStringArray(Node: TJsonNode): TArray<string>;      // nil/null -> empty; non-array or non-string item raises EJsonError
```

`TBytes` comes from `SysUtils`. Scalar arrays are `TArray<string>`, `TArray<Int64>`, `TArray<Double>` and `TArray<Boolean>`; `OpenApi.Json` has `<Kind>ArrayToJson` and `JsonTo<Kind>Array` for each (`StringArray`, `Int64Array`, `DoubleArray`, `BooleanArray`).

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

function DefaultTransport: THttpTransport;   // WinHTTP on Windows, fphttpclient on FPC non-Windows, TNetHttpTransport on Delphi non-Windows; caller owns it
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
    procedure AddArray(const Name: string; const Values: TArray<string>);  // form, explode=true: name=a&name=b
    function ToQueryString: string;                              // '' or '?a=1&b=2'
  end;

function EncodePathSegment(const S: string): string;
```

Retries: exponential backoff with full jitter, `Random * Min(MaxRetryDelayMs, 500 * 2^attempt)`; honour `Retry-After` (seconds or HTTP date); when `Retry-After` exceeds `MaxRetryDelayMs`, stop and raise with `RetryAfterMs` set. Transport errors are retried like 503 when `CanRetryRequest`.

## Generated code (by `generator/`)

One models unit and one API unit per tag, names from the `--unit-prefix` option (e.g. `Trackberry`):

- `<Prefix>.Models.pas`: one class per schema `T<Prefix?><SchemaName>` (the class prefix is an option, default `T`). Per property: a private field, a property, `Has<Prop>: Boolean` (present in JSON / set by code), and for nullable properties `<Prop>IsNull: Boolean`. `class function FromJson(Node: TJsonNode): T...; function ToJson: TJsonNode;`. Unknown members are kept in `AdditionalProperties: TJsonNode` so round-trips do not lose data. `oneOf`/`anyOf` without a usable discriminator is a raw `TJsonNode` property; with a discriminator, a base class plus one subclass per mapping and a `FromJson` that dispatches. `allOf` is flattened, except under a schema with a `discriminator`: schemas that list it (directly or through other such schemas) become subclasses chained level by level, and each class with descendants dispatches over its own subtree. Limitation: a schema whose allOf lists two classes of such a tree (`allOf: [Base, Mid]`) derives from the first one reached, here `TBase`.
  - Collections: arrays of objects are `TObjectList<TFoo>` (owning). The parent owns an assigned list and frees it; assigning the same list again is a no-op. `<Foo>ListFromJson(Node): TObjectList<TFoo>` (nil for nil and null, EJsonError for any other non-array) and `<Foo>ListToJson(List): TJsonNode` are unit-level functions declared after the classes, also used for request bodies and results. Arrays of scalars are `TArray<string>`, `TArray<Int64>`, `TArray<Double>`, `TArray<Boolean>`.
  - Enums: a string enum is an enumerated type with an unknown member first: `TShipmentStatus = (ssUnknown, ssInTransit, ssArrived)`. The member prefix is the lowercase initials of the type name's words (at least two letters, `ss` for `ShipmentStatus`), extended by more letters of each word until every member name is free in the unit's global scope; members are claimed globally, so they never collide with types, functions or other enums' members. `ShipmentStatusToText(Value): string` and `ShipmentStatusFromText(Text): TShipmentStatus` convert (unknown and unlisted values map to the unknown member, which writes `''`). Equal enumerations share one type: equality is the list of values only (descriptions and examples do not count). Names do not depend on the order the schemas are visited: the generator finds the enumerations first, then names them in order of (type name stem, values), the stem being the shortest, then alphabetically first, name the enumeration was met under. A property `Status` comes with a raw `StatusText: string`: setting either updates the other (an unlisted text reads as the unknown member), `ToJson` writes the text, so unknown values round-trip; an enum whose text is empty (the unknown member assigned, or `StatusIsNull := False` after null) is omitted, so an empty string is never written (and a received `""` reads as not set). Nullable enums keep `StatusIsNull`. Query and header parameters of an enum type take the enum and are omitted when it is the unknown member; a path parameter raises `EArgumentException` for the unknown member. There is no way to send a value the enumeration does not list through a typed parameter.
  - Dates: `date-time` is a `TDateTime` (UTC) and `date` a `TDate`, each with `<Prop>Text: string` (the JSON text) and read-only `<Prop>IsValid: Boolean`. Reading parses with `OpenApi.Types.TryParseIso8601`/`TryParseIsoDate`; when the text is not a valid date, the text is kept, the value is 0 and `IsValid` is False. Setting the typed value formats the text (`FormatIso8601`, `FormatIsoDate`) and sets `IsValid`; setting the text re-parses. `ToJson` writes the text (omitted when empty, like enums), so an untouched value round-trips exactly (including a `+02:00` offset). A `TDate` holds whole days: the setter drops the time of day. Query and path values are formatted with the same helpers.
  - XMLDoc: types, properties and API methods get `/// <summary>` (and `<remarks>`, `<param name="x">`), ASCII only (accents folded), XML-escaped, wrapped at 100 columns.
  - Generated code writes no RTL unit qualifier (`SysUtils.`, `System.`): the unit names differ between compilers. The few RTL identifiers it uses unqualified (`TObject`, `TObjectList`, `TArray`, `TBytes`, `TDateTime`, `TDate`, `Low`, `High`, `Succ`, `Length`, `SetLength`) are reserved, so a schema or parameter with such a name is renamed (`TBytes2`, `Length_`). Runtime names are written qualified (`OpenApi.Json.TJsonNode`, `OpenApi.Types.FormatIso8601`).
- `<Prefix>.Api.<Tag>.pas`: one unit per tag (the first tag of the operation, `<Tag>` in PascalCase, unique ignoring case with a numeric suffix, and with a trailing underscore when it is a reserved word such as `Label`, `Type` or `Set`: `<Prefix>.Api.Label_`; operations without a tag are `Default`, so `<Prefix>.Api.Default`). There is no `<Prefix>.Api.pas`: nothing is shared between the tags, and a facade would only make every client link every tag. Each unit holds the class `T<Prefix><Tag>Api` and the `T<Operation>Params` classes of its operations, and uses only the units it needs. A tag whose operations are all unmapped gets no unit (its skipped operations are reported on stderr); the skipped operations of a tag that has a unit are listed in that unit's header comment (spec text in `//` comments is reduced to one line of ASCII, with braces turned into parentheses). Units come out in tag order, so the output stays deterministic. Models stay one unit. The class holds a reference to a `TApiClientBase`; one method per operation, named from `operationId` in PascalCase. Required parameters are positional; optional query parameters come in a generated `T<OperationId>Params` class (nil = none). The request body is the model instance (caller keeps ownership). The result is the model instance (caller frees it), or `TJsonNode` when the response schema is not a named/flattenable object, or nothing for 204. A file download returns `TBytes`.

- Runtime namespace: the templates and the runtime say `OpenApi.<Unit>`. `NAME` must be a dotted Pascal name without reserved words and not start with an RTL scope (`System`, `Data`, `Winapi`, `Vcl`, `Fmx`, `Soap`, `Xml`, `Web`, `Datasnap`, `Generics`, ...). Only the runtime's own unit names are renamed (`OpenApi.Json`, `Types`, `Client`, `Hash`, `Http`, `Http.WinHttp`, `Http.FpHttp`, `Http.NetHttp`), so a user unit such as `OpenApi.Pets.Models` is left alone. `--runtime-namespace NAME` makes the generator write `NAME.<Unit>` instead (uses clauses and qualified identifiers, never inside string literals or comments), and the first identifier of `NAME` is reserved for member names the way `OpenApi` is. `openapi-pascal runtime --namespace NAME --output DIR` copies `runtime/*.pas` with the file names, `unit` lines, cross-unit references and the unit names in comments and messages renamed (a plain textual rename of `OpenApi.`), so a generated SDK and its runtime can live under `NAME`. Both default to `OpenApi`.

Every generated identifier that collides with a Pascal reserved word or a `TObject` member gets a trailing underscore (`Type_`, `End_`, `ClassName_`); the JSON name is kept in a string constant.

## Runtime as built (deviations and additions)

- `OpenApi.Types` (new, listed in the generated-code section above) holds `ParseIso8601`/`TryParseIso8601`/`FormatIso8601`, `TryParseIsoDate`/`FormatIsoDate`, `Int64ToText`/`BooleanToText`/`DoubleToText`/`JoinValues` (query and path text), `ErrorText`/`ErrorMessage`, `TextToInt64`/`TextToInt`/`TextToIntDef` (FPC's `StrToInt*` take `AnsiString`; a cast would be warning W1057 on Delphi), `InvariantFormatSettings`, `FormatDoubleInvariant`, `TryStrToDoubleInvariant`, `StrToDoubleInvariant` and `UtcNow`. `OpenApi.Json` uses it. ISO 8601: no zone means UTC, date-only is midnight UTC, digits beyond milliseconds are truncated, `FormatIso8601` writes `.fff` only when the milliseconds are non-zero. Dates before 1899-12-30 with a time of day hit the usual TDateTime negative-value quirk; date-only values are fine.
- `TQueryBuilder.ToQueryString` returns `string` (an empty string, or `?a=1&b=2`, pure ASCII). It is not called `ToString` because that would have to be an `AnsiString` override under FPC 3.2.2.
- JSON: `Items(I)` also works on objects (value at position I). Duplicate member names: the last value wins and keeps the first position. A lone or mismatched surrogate in a `\u` escape is a parse error. `StringToUtf8Bytes` writes U+FFFD for a lone surrogate; `Utf8BytesToString` skips a leading BOM and turns invalid sequences (overlong forms, encoded surrogates, truncation) into U+FFFD. Parse errors read `JSON parse error at position N (line L, column C): ...`; nesting deeper than 512 is `maximum nesting depth of 512 exceeded`. Output escapes only `"`, `\` and control characters (as `\u00XX`); everything else, including non-BMP characters, is written as is. `NewDouble` writes the shortest text that reads back exactly and rejects NaN/Infinity with `EJsonError`. Negative zero is written as `-0`.
- Http: `THttpHeaders` also has `Clear` and `Assign(Source)`; `EHttpTransportError.CreateTransport(Msg, IsTimeout)` is the constructor to use. `AsciiLowerCase` is exported. Transports do not follow redirects (a 3xx comes back as a response and `TApiClientBase` raises `EApiError` for it). `TWinHttpTransport` joins repeated request header names with `, `.
- Client: `UtcNow: TDateTime; virtual` is a protected hook next to `Sleep`/`Random` so Retry-After dates can be tested; `ParseRetryAfterMs(Value, Now)` and `EApiError.CreateApi(...)` are public. `PrepareRequest` runs once per `Send`, after the default headers and the `Extra` headers (an `Extra` name replaces the default of that name), and before `CanRetryRequest`, so a hook that adds `Idempotency-Key` makes a POST retryable and the same key is sent on every attempt. `RetryAfterMs` on `EApiError` is filled whenever the response has a parseable `Retry-After`. A `Retry-After` equal to `MaxRetryDelayMs` is honoured; only a larger one stops the retries. Non-retryable failures (and exhausted retries) raise `EApiError` for any status outside 200-299. The retry delay is `Retry-After` when present, else full jitter.
- Floats: `OpenApi.Types` converts Double text through the C runtime on every platform and compiler (`strtod` to read, `%.{n}e` formatting with the smallest n in 0..16 that reads back exactly), because FPC 3.2.2 and Delphi on Win64 do not round Double text correctly. Windows binds `strtod`/`sprintf` from `msvcrt.dll` (the Double goes to `sprintf` as its Int64 bit pattern, which avoids `varargs`); other targets bind libc `strtod`/`snprintf` (FPC: `external 'c'` plus `{$LINKLIB c}`, `snprintf` declared `cdecl; varargs`). `TryStrToDoubleInvariant` accepts only JSON number grammar and rejects values beyond the Double range. Tests build exact doubles with `StrToDoubleInvariant`, not Pascal literals, since the compilers' own literal readers have the same rounding problem.
- Source files are pure ASCII (FPC on Linux does not assume UTF-8 source); write non-ASCII characters as `#$00E9` and surrogate pairs as `#$D83D#$DE00`. `scripts/test.sh` fails when `runtime/` or `tests/` contains a non-ASCII byte.
- TLS (`TFpHttpTransport`, non-Windows): certificates and host names are verified with OpenSSL against the system CA store, or `CaFile`/`CaPath` when set. FPC 3.2.2's `fphttpclient` verifies nothing, so the transport supplies its own `OnGetSocketHandler` handler (a `TOpenSSLSocketHandler` subclass) that sets peer verification, the expected host name/IP (`X509_VERIFY_PARAM_set1_host`/`set1_ip_asc`, loaded with `GetProcAddress`) and checks `SSL_get_verify_result` after the handshake. It fails closed: a failed setup or verification raises `EHttpTransportError` and never falls back to an unverified connection. `InsecureSkipVerify` (default `False`) is the explicit opt-out for tests. On non-Windows targets the transport also patches FPC's `openssl` unit before first use, under a critical section (`DLLVersions` gets `.3`; on macOS `DLLSSLName`/`DLLUtilName` point into the Homebrew/MacPorts lib directory, or `OpenSslLibDir`), because FPC 3.2.2 only probes OpenSSL <= 1.1 names. `DLLVersions` exists only in that non-Windows branch of FPC's `openssl.pas`, so the patching is wrapped in the same condition FPC uses (`{$IF NOT DEFINED(WINDOWS) AND NOT DEFINED(OS2)}`, via the unit-local symbol `OPENAPI_PATCH_SSL_NAMES`). On Windows FPC 3.2.2 tries `ssleay32.dll`, `libssl32.dll` and `libssl-1_1[-x64].dll` (utility library `libeay32.dll`, `libcrypto-1_1[-x64].dll`) and has no OpenSSL 3 names: a Windows program that uses `TFpHttpTransport` ships OpenSSL 1.1 DLLs or sets `DLLSSLName`/`DLLUtilName` (unit `openssl`) to the OpenSSL 3 names before the first request (see README). CI compiles a program that uses the unit on windows-latest, compile only. `CaFile`/`CaPath`: the one that is empty is passed to OpenSSL as nil, since OpenSSL 3 rejects an empty string. Env-gated tests: `OPENAPI_PASCAL_TLS_TESTS=1` (badssl.com), run in CI on Linux and Windows through `DefaultTransport`.
- Strings: nothing that carries user text is stored in a `TStringList`. `TJsonNode` keeps member names and `THttpHeaders` keeps names and values in dynamic arrays of `string` (growth by doubling; lookups stay linear). `scripts/test.sh` runs the suite a second time with `OPENAPI_PASCAL_TEST_CP=1252` (the test program sets `DefaultSystemCodePage := 1252`) to simulate Windows.
- Header injection: `THttpHeaders.Add`/`SetValue` raise `EArgumentException` for CR, LF or NUL in a name or value, for `:` in a name and for an empty name. Transports can therefore write header lines without further escaping.
- `TQueryBuilder.AddArray(Name, TArray<string>)` is the only overload; `EncodePathSegment` turns a segment that is exactly `.` or `..` into `%2E` / `%2E%2E` (dot segments get resolved by servers and proxies); anything longer or containing other characters is unchanged.
- `TApiClientBase.Send` sets `Accept: application/json` only when `Extra` has no `Accept` (generated code passes the right one for binary or text results). `Content-Type` and `User-Agent` keep the rule that an `Extra` name replaces the default.
- ISO 8601: an offset needs two minute digits after a colon (`+01:` is rejected; `+01`, `+0100`, `+01:00` are fine); a leap second (`:60`) is accepted and clamped to `:59.999`. `UtcNow` on Windows builds the value with `EncodeDate`/`EncodeTime` from `Windows.TSystemTime` (FPC's `SysUtils` has a different `TSystemTime`).
- `runtime/OpenApi.Http.NetHttp.pas` (`TNetHttpTransport`, Delphi only, `{$IFDEF FPC}{$MESSAGE ERROR}`): System.Net.HttpClient (`THTTPClient`), so TLS and proxy settings come from the platform on Windows, macOS, iOS, Android and Linux (FireMonkey). It follows the WinHTTP contract: no exception for an HTTP status, `EHttpTransportError` for transport failures (it catches `ENetException`, the base class of the System.Net.URLClient and HttpClient exceptions, and puts the class name in the message; `IsTimeout` is best effort: `THTTPClient` has no timeout exception class, so it is set when the text says timed out or timeout, or carries the Windows error code 12002), `HandleRedirects := False`, one `THTTPClient` per request (so the transport is safe to share), raw bytes for the request and response bodies, every response header copied, repeated request header names joined with ", ". `TimeoutMs` becomes `ConnectionTimeout` and `ResponseTimeout` from Delphi 10.1 Berlin (`CompilerVersion >= 31`); on Seattle the platform default applies. Cookies are off (`AllowCookies := False`). `ProxyUrl` (`host:port` or `http://host:port`) sets `ProxySettings` (`TProxySettings.Create(URL)`; Seattle falls back to host and port); empty means the platform's own settings. Written against the Delphi 10 Seattle API and not compiled by the FPC CI; the Delphi build is the check. `DefaultTransport` returns it on Delphi when the target is not Windows (Windows keeps WinHTTP; `TNetHttpTransport` can still be created explicitly there).
- WinHTTP: the session uses automatic proxy detection (`WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY`, falling back to the default proxy when the system rejects it with `ERROR_INVALID_PARAMETER`, i.e. before Windows 8.1) and enables TLS 1.2 and 1.3 (`WINHTTP_OPTION_SECURE_PROTOCOLS`; TLS 1.2 only if the system rejects the 1.3 bit). `TWinHttpTransport.ProxyUrl` (`host:port` or `http://host:port`, default empty) selects a named proxy instead. Server certificates are verified by the OS.
- Tests build with heaptrc (`-gh`); `scripts/test.sh` fails when heaptrc reports unfreed blocks. The test program ends with `ExitCode := ...` instead of `Halt`, because FPC's `Halt` leaves one heap block behind once the code page was changed at run time.
