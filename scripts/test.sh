#!/bin/sh
# Compiles the runtime test suite with Free Pascal and runs it.
# Exits non-zero when compilation fails or any assertion fails.
# Optional: OPENAPI_PASCAL_HTTP_URL=http://host:port/path enables the HTTP smoke test.
set -eu
cd "$(dirname "$0")/.."
FPC="${FPC:-$(command -v fpc || echo /opt/homebrew/bin/fpc)}"
mkdir -p build/units
"$FPC" -MDELPHIUNICODE -Sh -O1 -vewn -Furuntime -Futests -FEbuild -FUbuild/units tests/RuntimeTests.dpr
exec build/RuntimeTests
