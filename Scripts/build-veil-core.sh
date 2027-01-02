#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CORE_DIR="${VEIL_CORE_DIR:-$ROOT/../veil-core}"
OUT="$ROOT/Frameworks/VeilCore.xcframework"

if [ ! -x "$CORE_DIR/build-ios.sh" ]; then
    echo "error: veil-core not found at $CORE_DIR (set VEIL_CORE_DIR)" >&2
    exit 1
fi

"$CORE_DIR/build-ios.sh" "$OUT"
