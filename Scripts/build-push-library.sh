#!/usr/bin/env bash
# Builds libSimulatorPush.dylib, the library that `simnap push-bridge` delivers
# to. It is loaded into an app at launch, so the app itself does not change:
#   SIMCTL_CHILD_DYLD_INSERT_LIBRARIES=<path> xcrun simctl launch <udid> <bundle id>
# Usage: build-push-library.sh <output directory>
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${1:?usage: build-push-library.sh <output directory>}"
mkdir -p "$OUT"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

SDK="$(xcrun --sdk iphonesimulator --show-sdk-path)"
ARCH_FILES=()
for arch in arm64 x86_64; do
  dir="$WORK/$arch"
  mkdir -p "$dir"
  target="$arch-apple-ios14.0-simulator"
  xcrun --sdk iphonesimulator clang -target "$target" -isysroot "$SDK" \
    -c "$ROOT/SimulatorPushAutostart/autostart.c" -o "$dir/autostart.o"
  # One module, so the import of the package module is not needed.
  sed '/^import SimulatorPushCore$/d' "$ROOT/SimulatorPushAutostart/autostart.swift" > "$dir/autostart.swift"
  xcrun --sdk iphonesimulator swiftc -target "$target" -sdk "$SDK" -O \
    -emit-library -module-name SimulatorPush \
    -Xlinker -install_name -Xlinker @rpath/libSimulatorPush.dylib \
    "$ROOT"/SimulatorPushCore/*.swift "$dir/autostart.swift" "$dir/autostart.o" \
    -o "$dir/libSimulatorPush.dylib"
  ARCH_FILES+=("$dir/libSimulatorPush.dylib")
done
lipo -create "${ARCH_FILES[@]}" -output "$OUT/libSimulatorPush.dylib"
codesign --force --sign - "$OUT/libSimulatorPush.dylib"
echo "$OUT/libSimulatorPush.dylib"
