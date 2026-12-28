#!/bin/bash
# Führt die Tests aus. Die Command Line Tools finden Testing.framework ohne Xcode nicht von selbst.
set -euo pipefail
cd "$(dirname "$0")/.."
DEV="$(xcode-select -p)"
FW="$DEV/Library/Developer/Frameworks"
if [ -d "$FW/Testing.framework" ]; then
  exec swift test -Xswiftc -F -Xswiftc "$FW" -Xlinker -F -Xlinker "$FW" \
    -Xlinker -rpath -Xlinker "$FW" -Xlinker -rpath -Xlinker "$DEV/Library/Developer/usr/lib" "$@"
fi
exec swift test "$@"
