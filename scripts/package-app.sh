#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="${APP_NAME:-SampleStride}"
APP_VERSION_SOURCE="${APP_VERSION_SOURCE:-$ROOT_DIR/Sources/SampleStride/AppVersion.swift}"
OUTPUT_DIR="${OUTPUT_DIR:-$ROOT_DIR/dist}"
SPARKLE_FEED_URL="${SPARKLE_FEED_URL:-}"
SPARKLE_PUBLIC_ED_KEY="${SPARKLE_PUBLIC_ED_KEY:-}"
SPARKLE_PRIVATE_KEY="${SPARKLE_PRIVATE_KEY:-}"
APP_DIR="$OUTPUT_DIR/${APP_NAME}.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
FRAMEWORKS_DIR="$CONTENTS_DIR/Frameworks"
EXECUTABLE_PATH="${EXECUTABLE_PATH:?Set EXECUTABLE_PATH to the built executable}"
RESOURCE_BUNDLE_PATH="${RESOURCE_BUNDLE_PATH:?Set RESOURCE_BUNDLE_PATH to the SwiftPM resource bundle}"
SPARKLE_FRAMEWORK_PATH="${SPARKLE_FRAMEWORK_PATH:?Set SPARKLE_FRAMEWORK_PATH to the universal Sparkle.framework}"
PLIST_PATH="$CONTENTS_DIR/Info.plist"
ICON_SOURCE="$ROOT_DIR/Sources/$APP_NAME/Resources/SampleStrideIcon.png"
ICON_TARGET="$RESOURCES_DIR/SampleStrideIcon.png"
ICONSET_DIR="$OUTPUT_DIR/SampleStride.iconset"
ICNS_PATH="$RESOURCES_DIR/SampleStride.icns"

fail() {
  printf 'error: %s\n' "$1" >&2
  exit 1
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || fail "Missing required command: $1"
}

extract_value() {
  local key="$1"
  perl -ne "if (/${key} = \"([^\"]+)\"/) { print \$1; exit }" "$APP_VERSION_SOURCE"
}

derive_public_ed_key() {
  /usr/bin/env swift - <<'SWIFT'
import CryptoKit
import Foundation

guard let encodedKey = ProcessInfo.processInfo.environment["SPARKLE_PRIVATE_KEY"],
      let privateKeyData = Data(base64Encoded: encodedKey),
      let privateKey = try? Curve25519.Signing.PrivateKey(rawRepresentation: privateKeyData)
else {
    exit(1)
}

print(privateKey.publicKey.rawRepresentation.base64EncodedString())
SWIFT
}

write_info_plist() {
  # Preserve document type declarations and all other canonical app metadata.
  python3 - "$ROOT_DIR/Sources/$APP_NAME/Info.plist" "$PLIST_PATH" "$1" "$2" "$SPARKLE_FEED_URL" "$SPARKLE_PUBLIC_ED_KEY" "$RESOURCE_BUNDLE_PATH" <<'PLIST'
import plistlib
import sys
from pathlib import Path
source, target, version, build, feed, public_key, resources = sys.argv[1:]
with open(source, "rb") as file:
    info = plistlib.load(file)
# SwiftPM lowercases resource directory names (e.g. zh-hans.lproj).
# Advertise the canonical identifiers from the source localization directories.
locales = {p.stem.lower(): p.stem for p in (Path(source).parent / "Resources").glob("*.lproj")}
info.update(CFBundleShortVersionString=version, CFBundleVersion=build,
            CFBundleIconFile="SampleStride", CFBundleIconName="SampleStride", NSHighResolutionCapable=True,
            NSPrincipalClass="NSApplication",
            CFBundleLocalizations=sorted(locales.get(p.stem.lower(), p.stem) for p in Path(resources).glob("*.lproj")))
if feed:
    info["SUFeedURL"] = feed
if public_key:
    info["SUPublicEDKey"] = public_key
with open(target, "wb") as file:
    plistlib.dump(info, file, sort_keys=False)
PLIST
}

create_icns() {
  rm -rf "$ICONSET_DIR"
  mkdir -p "$ICONSET_DIR"

  sips -z 16 16 "$ICON_SOURCE" --out "$ICONSET_DIR/icon_16x16.png" >/dev/null
  sips -z 32 32 "$ICON_SOURCE" --out "$ICONSET_DIR/icon_16x16@2x.png" >/dev/null
  sips -z 32 32 "$ICON_SOURCE" --out "$ICONSET_DIR/icon_32x32.png" >/dev/null
  sips -z 64 64 "$ICON_SOURCE" --out "$ICONSET_DIR/icon_32x32@2x.png" >/dev/null
  sips -z 128 128 "$ICON_SOURCE" --out "$ICONSET_DIR/icon_128x128.png" >/dev/null
  sips -z 256 256 "$ICON_SOURCE" --out "$ICONSET_DIR/icon_128x128@2x.png" >/dev/null
  sips -z 256 256 "$ICON_SOURCE" --out "$ICONSET_DIR/icon_256x256.png" >/dev/null
  sips -z 512 512 "$ICON_SOURCE" --out "$ICONSET_DIR/icon_256x256@2x.png" >/dev/null
  sips -z 512 512 "$ICON_SOURCE" --out "$ICONSET_DIR/icon_512x512.png" >/dev/null
  sips -z 1024 1024 "$ICON_SOURCE" --out "$ICONSET_DIR/icon_512x512@2x.png" >/dev/null

  iconutil -c icns "$ICONSET_DIR" -o "$ICNS_PATH"
  rm -rf "$ICONSET_DIR"

  # macOS 26 uses the layered Icon Composer rendition; older macOS uses the ICNS above.
  local compiled_icons
  compiled_icons="$(mktemp -d "${TMPDIR:-/tmp}/samplestride-icons.XXXXXX")"
  if ! xcrun actool "$ROOT_DIR/Icon/SampleStride.icon" --compile "$compiled_icons" \
      --app-icon SampleStride --platform macosx --target-device mac \
      --minimum-deployment-target 14.0 --output-format human-readable-text --errors --warnings \
      --output-partial-info-plist "$compiled_icons/partial.plist"; then
    rm -rf "$compiled_icons"
    return 1
  fi
  cp "$compiled_icons/Assets.car" "$RESOURCES_DIR/Assets.car"
  rm -rf "$compiled_icons"
}

copy_sparkle_framework() {
  [[ -d "$SPARKLE_FRAMEWORK_PATH" ]] || fail "Sparkle framework not found: $SPARKLE_FRAMEWORK_PATH"
  mkdir -p "$FRAMEWORKS_DIR"
  ditto "$SPARKLE_FRAMEWORK_PATH" "$FRAMEWORKS_DIR/Sparkle.framework"
}

main() {
  require_cmd python3
  require_cmd perl
  require_cmd ditto
  require_cmd sips
  require_cmd iconutil
  require_cmd install_name_tool
  require_cmd codesign

  [[ -f "$EXECUTABLE_PATH" ]] || fail "Built executable not found: ${EXECUTABLE_PATH}"
  [[ -d "$RESOURCE_BUNDLE_PATH" ]] || fail "Resource bundle not found: ${RESOURCE_BUNDLE_PATH}"
  [[ -f "$APP_VERSION_SOURCE" ]] || fail "Version source file not found: ${APP_VERSION_SOURCE}"
  [[ -f "$ICON_SOURCE" ]] || fail "App icon source not found: ${ICON_SOURCE}"
  if [[ -n "$SPARKLE_FEED_URL" ]]; then
    [[ -n "$SPARKLE_PUBLIC_ED_KEY" ]] || fail "SPARKLE_PUBLIC_ED_KEY is required when SPARKLE_FEED_URL is set"
    if [[ -n "$SPARKLE_PRIVATE_KEY" ]]; then
      local derived_public_key
      derived_public_key="$(derive_public_ed_key)" || fail "Could not derive public key from SPARKLE_PRIVATE_KEY"
      [[ "$derived_public_key" == "$SPARKLE_PUBLIC_ED_KEY" ]] || fail "Sparkle public and private keys do not match"
    fi
  fi

  local marketing_version
  local build_number

  marketing_version="$(extract_value "marketingVersion")"
  build_number="$(extract_value "buildNumber")"

  [[ -n "$marketing_version" ]] || fail "Could not read marketingVersion from ${APP_VERSION_SOURCE}"
  [[ -n "$build_number" ]] || fail "Could not read buildNumber from ${APP_VERSION_SOURCE}"

  rm -rf "$APP_DIR"
  mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

  ditto "$EXECUTABLE_PATH" "$MACOS_DIR/$APP_NAME"
  chmod +x "$MACOS_DIR/$APP_NAME"
  install_name_tool -add_rpath "@executable_path/../Frameworks" "$MACOS_DIR/$APP_NAME"
  ditto "$RESOURCE_BUNDLE_PATH" "$RESOURCES_DIR/$(basename "$RESOURCE_BUNDLE_PATH")"
  ditto "$ICON_SOURCE" "$ICON_TARGET"
  copy_sparkle_framework
  create_icns
  write_info_plist "$marketing_version" "$build_number"
  codesign --force --deep --sign - "$APP_DIR" >/dev/null
  codesign --verify --deep --strict "$APP_DIR"

  printf 'Packaged app: %s\n' "$APP_DIR"
}

main "$@"
