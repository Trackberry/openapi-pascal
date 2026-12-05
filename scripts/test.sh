#!/bin/sh
# Compiles the runtime test suite with Free Pascal and runs it.
# Exits non-zero when compilation fails or any assertion fails.
# Optional: OPENAPI_PASCAL_HTTP_URL=http://host:port/path enables the HTTP smoke test.
set -eu
cd "$(dirname "$0")/.."
FPC="${FPC:-$(command -v fpc || echo /opt/homebrew/bin/fpc)}"
# Source files must be pure ASCII: FPC on Linux does not assume UTF-8 source, so a
# non-ASCII literal is read differently there. Write characters as #$00E9 etc.
TAB="$(printf '\t\r')"
BAD="$(LC_ALL=C grep -l "[^ -~$TAB]" runtime/*.pas tests/*.pas tests/*.dpr 2>/dev/null || true)"
if [ -n "$BAD" ]; then
  echo "Non-ASCII bytes found (use #\$XXXX character codes instead):" >&2
  echo "$BAD" >&2
  exit 1
fi
mkdir -p build/units
"$FPC" -MDELPHIUNICODE -Sh -O1 -vewn -Furuntime -Futests -FEbuild -FUbuild/units tests/RuntimeTests.dpr
exec build/RuntimeTests
