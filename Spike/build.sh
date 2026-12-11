#!/bin/bash
# Builds the Phase 0 command-line prototypes into build/spike/bin, after Tools/build-engines.sh.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
E="$ROOT/build/engines"
BIN="$ROOT/build/spike/bin"
mkdir -p "$BIN"
SWIFT=(swiftc -O -target arm64-apple-macos14.0 -Xcc -I"$E/include" -L"$E/lib")
SYSTEM=(-framework CoreFoundation -framework Security -framework SystemConfiguration)

"${SWIFT[@]}" -import-objc-header "$ROOT/Spike/scanner/bridge.h" \
    "$ROOT/Spike/scanner/SignatureTypes.swift" "$ROOT/Spike/scanner/main.swift" -o "$BIN/scanner.new" \
    -lclamav_static -lclammspack_static -lclamav_rust -lssl -lcrypto -lpcre2-8 -ljson-c -lxml2 -lz -lbz2 -liconv \
    "${SYSTEM[@]}"
"${SWIFT[@]}" -import-objc-header "$ROOT/Spike/engine/bridge.h" "$ROOT/Spike/engine/main.swift" -o "$BIN/engine.new" \
    -lyara_x_capi -liconv "${SYSTEM[@]}"
mv "$BIN/scanner.new" "$BIN/scanner"
mv "$BIN/engine.new" "$BIN/engine"
echo "built $BIN/scanner and $BIN/engine"
swiftc -O -target arm64-apple-macos14.0 "$ROOT/Spike/watch/main.swift" -o "$BIN/watch"
echo "built $BIN/watch"
