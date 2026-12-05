# openapi-pascal

Generate Object Pascal client libraries from an OpenAPI 3.x description, for **Delphi and Free Pascal** from one codebase.

Work in progress. The design is in [CONTRACT.md](CONTRACT.md).

- The generated code and the runtime use no Delphi-only libraries (no `System.Net.HttpClient`, no `System.JSON`), so they compile with Delphi 2009 or later and with Free Pascal 3.2+.
- HTTP goes through a small transport interface: WinHTTP on Windows (HTTPS through the OS, no OpenSSL DLLs), `fphttpclient` on Free Pascal elsewhere, or your own (Indy, ICS, ...).
- JSON, SHA-256/HMAC and Base64 are plain Pascal in `runtime/`.
- OpenAPI 3.1 null unions, `oneOf` with discriminators, `allOf` and unknown members are handled.

MIT licensed.

## Runtime

The Pascal units in `runtime/` compile unchanged with Free Pascal 3.2+ and Delphi 2009+. `scripts/test.sh` builds and runs the self-contained test suite with Free Pascal; set `OPENAPI_PASCAL_HTTP_URL` to also run an HTTP smoke test against a URL of your choice.

### HTTPS with Free Pascal (non-Windows)

`TFpHttpTransport` uses OpenSSL, loaded at run time. What you need:

- OpenSSL 3.x (or 1.1) shared libraries: `libssl.so.3` / `libcrypto.so.3` on Linux (package `libssl3`, present on current distributions), `libssl.3.dylib` / `libcrypto.3.dylib` on macOS (`brew install openssl@3`). FPC 3.2.2's own `openssl` unit only knows names up to OpenSSL 1.1; the transport adds the `.3` names before first use, so no `-dev` symlink is needed. On macOS it also looks in the Homebrew (`/opt/homebrew/opt/openssl@3/lib`, `/usr/local/opt/openssl@3/lib`) and MacPorts directories; set `OpenSslLibDir` (unit `OpenApi.Http.FpHttp`) to use another directory.
- A CA bundle. Certificates and host names are verified (the stock `fphttpclient` of FPC 3.2.2 verifies nothing). The system store is used (OpenSSL's default paths, plus `/etc/ssl/cert.pem` and the usual distro bundle files, and `SSL_CERT_FILE`/`SSL_CERT_DIR`); `CaFile` and `CaPath` on the transport replace it. If verification cannot be set up, the request raises `EHttpTransportError` rather than connecting unverified.

`scripts/test.sh` with `OPENAPI_PASCAL_TLS_TESTS=1` also checks that expired, self-signed and wrong-host certificates (badssl.com) are rejected; this needs network access.
