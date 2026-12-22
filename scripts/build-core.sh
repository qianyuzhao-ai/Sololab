#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root/core"
export CARGO_TARGET_DIR="$root/core/target"
export MACOSX_DEPLOYMENT_TARGET=27.0
profile="${1:-debug}"
case "$profile" in
  debug) cargo_profile=dev ;;
  release) cargo_profile=release ;;
  *) echo "Usage: $0 [debug|release]" >&2; exit 2 ;;
esac
cargo build --locked -p sololab-core --bin sololab-bindgen --features bindgen
cargo build --locked -p sololab-core --lib --profile "$cargo_profile"
lib="$CARGO_TARGET_DIR/$profile"
out="$root/app/Generated"
if [[ -f "$out/.profile" &&
      "$(cat "$out/.profile")" == "$profile" &&
      "$out/.profile" -nt "$lib/libsololab_core.a" &&
      "$out/.profile" -nt "$CARGO_TARGET_DIR/debug/sololab-bindgen" &&
      "$out/.profile" -nt "$root/scripts/build-core.sh" &&
      -f "$out/Bindings/sololab_core.swift" &&
      -d "$out/sololab_coreFFI.xcframework" ]]; then
    exit 0
fi
tmp="$(mktemp -d "$CARGO_TARGET_DIR/bridge.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/headers" "$tmp/generated/Bindings"
"$CARGO_TARGET_DIR/debug/sololab-bindgen" generate --metadata-no-deps "$lib/libsololab_core.dylib" -l swift -n -o "$tmp"
mv "$tmp/sololab_core.swift" "$tmp/generated/Bindings/"
mv "$tmp/sololab_coreFFI.h" "$tmp/headers/"
mv "$tmp/sololab_coreFFI.modulemap" "$tmp/headers/module.modulemap"
xcodebuild -create-xcframework -library "$lib/libsololab_core.a" -headers "$tmp/headers" -output "$tmp/generated/sololab_coreFFI.xcframework"
echo "$profile" > "$tmp/generated/.profile"
if [[ -d "$out" ]]; then mv "$out" "$tmp/old"; fi
mv "$tmp/generated" "$out"
