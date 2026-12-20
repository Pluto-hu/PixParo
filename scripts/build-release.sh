#!/usr/bin/env bash
# Build and validate a universal ad-hoc-signed app, DMG, ZIP and checksums.
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUTPUT_DIR="${OUTPUT_DIR:-$ROOT_DIR/dist}"
cd "$ROOT_DIR"
VERSION="$(python3 scripts/check-release-version.py)"
STEM="PixParo-${VERSION}-macOS-universal"
STAGING="$(mktemp -d "${TMPDIR:-/tmp}/pixparo-release.XXXXXX")"
trap 'rm -rf "$STAGING"' EXIT

for arch in arm64 x86_64; do
  swift build --configuration release --arch "$arch"
done
ARM_DIR="$(swift build --configuration release --arch arm64 --show-bin-path)"
INTEL_DIR="$(swift build --configuration release --arch x86_64 --show-bin-path)"
lipo -create "$ARM_DIR/PixParo" "$INTEL_DIR/PixParo" -output "$STAGING/PixParo"
lipo "$STAGING/PixParo" -verify_arch arm64 x86_64

EXECUTABLE_PATH="$STAGING/PixParo" \
RESOURCE_BUNDLE_PATH="$ARM_DIR/PixParo_PixParo.bundle" \
SPARKLE_FRAMEWORK_PATH="$ROOT_DIR/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" \
OUTPUT_DIR="$OUTPUT_DIR" bash scripts/package-app.sh
APP="$OUTPUT_DIR/PixParo.app"
lipo "$APP/Contents/MacOS/PixParo" -verify_arch arm64 x86_64
lipo "$APP/Contents/Frameworks/Sparkle.framework/Sparkle" -verify_arch arm64 x86_64
python3 - "$APP/Contents/Info.plist" "$VERSION" <<'CHECK'
import plistlib
import sys
with open(sys.argv[1], "rb") as file:
    info = plistlib.load(file)
assert info["CFBundleShortVersionString"] == sys.argv[2]
assert info["LSMinimumSystemVersion"] == "14.0"
assert info.get("SUEnableAutomaticChecks") is True
assert info["UTExportedTypeDeclarations"][0]["UTTypeIdentifier"] == "com.pixparo.session"
assert {"en", "zh-Hans"} <= set(info["CFBundleLocalizations"])
CHECK

OUTPUT_DIR="$OUTPUT_DIR" DMG_PATH="$OUTPUT_DIR/$STEM.dmg" bash scripts/package-dmg.sh
hdiutil verify "$OUTPUT_DIR/$STEM.dmg"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUTPUT_DIR/$STEM.zip"
# Check the actual downloadable ZIP, including executable bits and nested signatures.
ditto -x -k "$OUTPUT_DIR/$STEM.zip" "$STAGING/extracted"
codesign --verify --deep --strict "$STAGING/extracted/PixParo.app"
[[ -x "$STAGING/extracted/PixParo.app/Contents/MacOS/PixParo" ]]
(cd "$OUTPUT_DIR" && shasum -a 256 "$STEM.dmg" "$STEM.zip" > SHA256SUMS.txt)
printf 'Release files: %s/%s.{dmg,zip} and SHA256SUMS.txt\n' "$OUTPUT_DIR" "$STEM"
