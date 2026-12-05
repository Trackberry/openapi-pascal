#!/bin/sh
# Compiles the runtime test suite with Free Pascal and runs it.
# Exits non-zero when compilation fails or any assertion fails.
# Optional: OPENAPI_PASCAL_HTTP_URL=http://host:port/path enables the HTTP smoke test;
# OPENAPI_PASCAL_TLS_TESTS=1 enables the badssl.com certificate tests (network).
# Built with heaptrc (-gh): the run also fails when heaptrc reports unfreed blocks.
# Built with all messages on (-vewnh): the run also fails on any warning or hint
# (scripts/check-fpc-output.sh).
# The suite runs twice, the second time with the system code page forced to 1252
# (OPENAPI_PASCAL_TEST_CP) to simulate Windows, where AnsiString would lose non-ANSI text.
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
# -B rebuilds every unit, so a hint is never hidden by an up-to-date unit file.
set +e
"$FPC" -MDELPHIUNICODE -Sh -O1 -gh -vewnh -B -Furuntime -Futests -FEbuild -FUbuild/units tests/RuntimeTests.dpr > build/compile.log 2>&1
code=$?
set -e
cat build/compile.log
[ "$code" -eq 0 ] || exit "$code"
sh scripts/check-fpc-output.sh build/compile.log

# heaptrc prints "N unfreed memory blocks : B" at exit (on Linux even when N is 0, after a "Heap dump by heaptrc" header): only a non-zero N is a leak.
run_suite() {
  label="$1"
  out="build/test-output-$label.log"
  set +e
  build/RuntimeTests > "$out" 2>&1
  code=$?
  set -e
  cat "$out"
  if grep -Eq "^[[:space:]]*[1-9][0-9]* unfreed memory blocks" "$out"; then
    echo "heaptrc reported leaked memory in the $label run" >&2
    code=1
  fi
  return $code
}

status=0
run_suite default || status=1
OPENAPI_PASCAL_TEST_CP=1252 run_suite cp1252 || status=1
exit $status
