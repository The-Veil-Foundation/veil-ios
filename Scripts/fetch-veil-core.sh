#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/Frameworks/VeilCore.xcframework"
VERSION="${VEIL_CORE_VERSION:-v0.2.7}"
URL="https://github.com/The-Veil-Foundation/veil-core/releases/download/${VERSION}/veil-core-ios-xcframework.zip"

if [ -n "${VEIL_CORE_DIR:-}" ] || [ -x "$ROOT/../veil-core/build-ios.sh" ]; then
    echo "Local veil-core checkout detected; building from source..."
    exec "$ROOT/Scripts/build-veil-core.sh"
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "Downloading VeilCore.xcframework ($VERSION)..."
curl -fsSL "$URL" -o "$TMP/xcframework.zip"
rm -rf "$OUT"
mkdir -p "$ROOT/Frameworks"
unzip -q "$TMP/xcframework.zip" -d "$ROOT/Frameworks"
echo "Installed $OUT"
