#!/bin/sh
# Fails (exit 1) when a Free Pascal compiler log contains a warning, a hint, an
# error or a fatal message. Usage: scripts/check-fpc-output.sh LOGFILE
#
# Allowed: the two hints about reading the compiler configuration file. Notes
# (-vn) are not checked: the RTL's generics units report "marked as inline is not
# inlined" at every specialization, which we cannot fix.
# Keep generator/test/fpc_output.rb in step with this filter.
set -eu
log="$1"
bad="$(grep -E '(Warning|Hint|Error|Fatal):' "$log" | grep -v 'reading config file' || true)"
if [ -n "$bad" ]; then
  echo "Compiler warnings or hints (the build must be clean):" >&2
  echo "$bad" >&2
  exit 1
fi
