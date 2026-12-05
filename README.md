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
