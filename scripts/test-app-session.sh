#!/usr/bin/env bash
# Loads the unsigned Debug app in a subprocess, without launching its App scene.
# Always build this checkout first, including during RED replay.
set -euo pipefail
source "$(dirname "$0")/env.sh"
cd "$ROOT"
scripts/build-apple.sh >&2
products="$ROOT/.build/xcode/Build/Products/Debug"
contents="$products/Parallux.app/Contents"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export PARALLUX_SESSION_PROBE="$tmp/SessionProbe"
xcrun swiftc -parse-as-library -target arm64-apple-macos26.0 -I "$products" -F "$products" \
  -Xlinker -rpath -Xlinker "$contents/MacOS" -Xlinker -rpath -Xlinker "$contents/Frameworks" \
  tools/appsession/SessionProbe.swift "$contents/MacOS/Parallux.debug.dylib" -o "$PARALLUX_SESSION_PROBE" >&2
"$PARALLUX_SESSION_PROBE" --check-load
# Only structured test events on stdout. Build/load failures do not count as RED.
go test -count=1 -tags appsession -json "$@" ./tools/appsession
