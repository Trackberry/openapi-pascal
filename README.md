# openapi-pascal

Generate Object Pascal client libraries from an OpenAPI 3.x description, for **Delphi and Free Pascal** from one codebase.

Work in progress. The design is in [CONTRACT.md](CONTRACT.md).

- The generated code and the runtime use no Delphi-only libraries (no `System.Net.HttpClient`, no `System.JSON`), so they compile with Delphi 10 Seattle or later and with Free Pascal 3.2.2 (`{$MODE DELPHIUNICODE}`). Free Pascal is the only compiler CI runs; the Delphi side follows its documentation.
- HTTP goes through a small transport interface: WinHTTP on Windows (HTTPS through the OS, no OpenSSL DLLs), `fphttpclient` on Free Pascal elsewhere, or your own (Indy, ICS, ...).
- JSON, SHA-256/HMAC and Base64 are plain Pascal in `runtime/`.
- OpenAPI 3.1 null unions, `oneOf` with discriminators, `allOf` and unknown members are handled.

## Generator

`generator/` is a Ruby program (standard library only, tested with Ruby 4.0) that reads an OpenAPI 3.0 or 3.1 description (JSON or YAML) and writes two units.

```sh
generator/exe/openapi-pascal --input openapi.json --output src/generated --unit-prefix Trackberry
```

| Option | Meaning |
| --- | --- |
| `--input FILE` | The description, `.json`, `.yaml` or `.yml`. Only local `$ref`s are followed. |
| `--output DIR` | Where `<Prefix>.Models.pas` and one `<Prefix>.Api.<Tag>.pas` per tag go. |
| `--unit-prefix NAME` | Unit name prefix (`Trackberry` gives `Trackberry.Models`, `Trackberry.Api.<Tag>`, `TTrackberry<Tag>Api`). |
| `--class-prefix T` | Prefix of the model classes (default `T`). |
| `--runtime-namespace NAME` | Unit name prefix of the runtime the generated code uses (default `OpenApi`, giving `OpenApi.Json`, ...). Use it with the `runtime` subcommand below. |
| `--header-comment TEXT` | Extra comment lines under the "generated, do not edit" header. |

#### Generated layout

The API is split per tag: `<Prefix>.Models.pas` plus one `<Prefix>.Api.<Tag>.pas` per tag (for example `Trackberry.Api.Shipments`). There is no `<Prefix>.Api.pas` any more, so change `uses Trackberry.Api` to the tag units you use. Operations without a tag are in `<Prefix>.Api.Default`; a tag that is a Pascal reserved word gets an underscore (`<Prefix>.Api.Label_`).

#### Runtime under your own namespace

The runtime units are called `OpenApi.Json`, `OpenApi.Types`, `OpenApi.Http`, ... Two generated SDKs, or another library with `OpenApi.*` units, would clash in one Delphi project. `openapi-pascal runtime` copies the runtime under a namespace of your choice, renaming the files, the `unit` lines and every reference between the units, and `--runtime-namespace` generates code against that copy:

```sh
openapi-pascal runtime --namespace Trackberry.Runtime --output src/runtime
openapi-pascal --input api.json --output src/api --unit-prefix Trackberry --runtime-namespace Trackberry.Runtime
```

Regenerate the runtime copy whenever you update this tool. The runtime keeps its own unit names in this repository; only the copy is renamed.

The output is deterministic (no timestamps, stable ordering), so CI can regenerate and `git diff --exit-code` against the committed files.

What you get, in short:

- **Models**: one class per schema with a property, a `Has<Prop>` flag and, for nullable properties (`type: [X, "null"]`, `nullable: true`, `oneOf: [{$ref}, {type: null}]`), a `<Prop>IsNull` flag. `FromJson`/`ToJson` round-trip, unknown members are kept in `AdditionalProperties`. Inline objects become `<Parent><Prop>` classes, `allOf` is flattened. String enums become enumerated types with an unknown member first (`TShipmentStatus = (ssUnknown, ssInTransit, ...)`, members prefixed with the type's initials) next to a `<Prop>Text` string that keeps unlisted values round-tripping, plus `ShipmentStatusToText`/`ShipmentStatusFromText`. `date-time` is a `TDateTime` (UTC) and `date` a `TDate`, each with `<Prop>Text` and a read-only `<Prop>IsValid` (an invalid string keeps its text, the value is 0, and `ToJson` writes the text back). Arrays of objects are `TObjectList<TFoo>` and arrays of scalars `TArray<string>`/`TArray<Int64>`/... Everything is documented with XMLDoc. A parent owns the objects assigned to its properties.
- **Unions**: `oneOf`/`anyOf` of `$ref`s with a discriminator (an explicit `propertyName`/`mapping`, or a property that is a `const` or one-value enum in every member) become a base class plus one subclass per member; the base `FromJson` dispatches and keeps an unknown value as a plain base object. Any other union is a raw `TJsonNode`.
- **API**: one unit and one class per first tag (`Trackberry.Api.Shipments` holds `TTrackberryShipmentsApi` and the parameter classes of its operations; operations without a tag go to `<Prefix>.Api.Default`), one method per operation named from `operationId`. Path and required query/header parameters are positional, optional query parameters and header parameters (`Idempotency-Key`, ...) go in a generated `T<Operation>Params` class (pass `nil` for none), the JSON body is the model instance (the caller keeps ownership), and the result is the model (the caller frees it), a `TJsonNode`, `TBytes` for downloads, `string` for text, or nothing for 204.
- **Skipped**: operations with a request body that is not JSON (`multipart/form-data`) get no method and are listed in a comment at the top of the API unit.
- Pascal is case-insensitive, so identifiers are made unique ignoring case (`Id`, `ID` become `Id`, `Id2`); reserved words and `TObject` members get a trailing underscore (`Type_`, `ClassName_`); names starting with a digit get an `N` prefix.

The generated code uses the runtime in `runtime/` (`OpenApi.Json`, `OpenApi.Types`, `OpenApi.Http`, `OpenApi.Client`) and compiles with Free Pascal 3.2.2 and Delphi 10 Seattle or later. RTL units are listed twice in a conditional uses clause (`System.SysUtils` on Delphi, `SysUtils` on FPC) and are never written qualified in the code, so a schema may be called `TBytes` or `Classes` without trouble. The generated code never uses `TStringList`, which stores `AnsiString` on Free Pascal and turns characters outside the ANSI code page into `?`. It does not use anonymous methods, inline variables, managed records or attributes. See `CONTRACT.md` for the dialect rules and the mapping in detail.

### Tests

```sh
generator/test/run
```

runs the Minitest suite with a plain Ruby install. `test_fpc_compile.rb` also compiles the generated units with Free Pascal when `fpc` and the runtime are found (`OPENAPI_PASCAL_RUNTIME=/path/to/runtime`, `FPC=/path/to/fpc`) and is skipped otherwise. `test_trackberry_spec.rb` generates the Trackberry API from a committed copy of its public description (`generator/test/fixtures/trackberry-2026-10-01.json`; set `TRACKBERRY_OPENAPI` to try another file).

MIT licensed.

## Runtime

The Pascal units in `runtime/` compile unchanged with Free Pascal 3.2.2 and Delphi 10 Seattle or later. `scripts/test.sh` builds and runs the self-contained test suite with Free Pascal, with all warnings and hints on (any warning or hint fails the run); set `OPENAPI_PASCAL_HTTP_URL` to also run an HTTP smoke test against a URL of your choice.

### HTTPS with Free Pascal (non-Windows)

`TFpHttpTransport` uses OpenSSL, loaded at run time. What you need:

- OpenSSL 3.x (or 1.1) shared libraries: `libssl.so.3` / `libcrypto.so.3` on Linux (package `libssl3`, present on current distributions), `libssl.3.dylib` / `libcrypto.3.dylib` on macOS (`brew install openssl@3`). FPC 3.2.2's own `openssl` unit only knows names up to OpenSSL 1.1; the transport adds the `.3` names before first use, so no `-dev` symlink is needed. On macOS it also looks in the Homebrew (`/opt/homebrew/opt/openssl@3/lib`, `/usr/local/opt/openssl@3/lib`) and MacPorts directories; set `OpenSslLibDir` (unit `OpenApi.Http.FpHttp`) to use another directory.
- A CA bundle. Certificates and host names are verified (the stock `fphttpclient` of FPC 3.2.2 verifies nothing). The system store is used (OpenSSL's default paths, plus `/etc/ssl/cert.pem` and the usual distro bundle files, and `SSL_CERT_FILE`/`SSL_CERT_DIR`); `CaFile` and `CaPath` on the transport replace it (either one alone is fine). If verification cannot be set up, the request raises `EHttpTransportError` rather than connecting unverified.

### Transports

`DefaultTransport` picks WinHTTP on Windows (no OpenSSL), `TFpHttpTransport` on Free Pascal elsewhere and `OpenApi.Http.NetHttp` (`TNetHttpTransport`, on `System.Net.HttpClient`) on Delphi for macOS, iOS, Android and Linux, so FireMonkey apps work out of the box. `TNetHttpTransport` is Delphi only and can also be created on Windows: add `OpenApi.Http.NetHttp` to the `uses` clause. Its connect and response timeouts need Delphi 10.1 Berlin; on Seattle the platform default applies. It is not compiled by this repository's CI (Free Pascal only).

### `TFpHttpTransport` on Windows

WinHTTP stays the default transport on Windows (`DefaultTransport`), and needs no OpenSSL. `OpenApi.Http.FpHttp` still compiles with FPC on Windows (CI checks it), and `TFpHttpTransport` can be used explicitly. FPC 3.2.2's `openssl` unit then looks for `ssleay32.dll`, `libssl32.dll` and `libssl-1_1.dll` / `libssl-1_1-x64.dll` (with `libeay32.dll`, `libcrypto-1_1.dll` / `libcrypto-1_1-x64.dll`) next to the program or on the `PATH`, and knows no OpenSSL 3 names. So either ship OpenSSL 1.1 DLLs, or set the names yourself before the first HTTPS request, for example `DLLSSLName := 'libssl-3-x64.dll'; DLLUtilName := 'libcrypto-3-x64.dll';` (unit `openssl`). The CA store is the one OpenSSL finds (there is no Windows certificate store lookup), so set `CaFile` to a PEM bundle such as the one from curl.se/ca. This path is only compile-tested.

`scripts/test.sh` with `OPENAPI_PASCAL_TLS_TESTS=1` also checks that expired, self-signed and wrong-host certificates (badssl.com) are rejected; this needs network access.
