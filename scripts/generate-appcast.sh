#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="${DIST_DIR:-$ROOT_DIR/dist}"
APPCAST_PATH="${APPCAST_PATH:-$DIST_DIR/appcast.xml}"
: "${DOWNLOAD_URL_PREFIX:?DOWNLOAD_URL_PREFIX is required}"
: "${RELEASE_LINK:?RELEASE_LINK is required}"
: "${SPARKLE_PRIVATE_KEY:?SPARKLE_PRIVATE_KEY is required}"
: "${UPDATE_ARCHIVE:?UPDATE_ARCHIVE is required}"
GENERATE_APPCAST="${GENERATE_APPCAST:-$ROOT_DIR/.build/artifacts/sparkle/Sparkle/bin/generate_appcast}"
[[ -x "$GENERATE_APPCAST" ]] || { echo 'error: Sparkle generate_appcast tool not found' >&2; exit 1; }
[[ -f "$UPDATE_ARCHIVE" ]] || { echo 'error: update archive not found' >&2; exit 1; }
STAGING="$(mktemp -d "${TMPDIR:-/tmp}/samplestride-appcast.XXXXXX")"
trap 'rm -rf "$STAGING"' EXIT
cp "$UPDATE_ARCHIVE" "$STAGING/"
# Preserve old entries; do not silently discard history on a network/server error.
status="$(curl -sSL --retry 3 --max-time 30 -o "$STAGING/previous.xml" -w '%{http_code}' "$RELEASE_LINK/releases/latest/download/appcast.xml")" || { echo 'error: could not fetch previous appcast' >&2; exit 1; }
case "$status" in
  200) mv "$STAGING/previous.xml" "$STAGING/appcast.xml" ;;
  404) rm -f "$STAGING/previous.xml" ;;
  *) echo "error: fetching previous appcast returned HTTP $status" >&2; exit 1 ;;
esac
printf '%s' "$SPARKLE_PRIVATE_KEY" | "$GENERATE_APPCAST" --ed-key-file - \
  --download-url-prefix "${DOWNLOAD_URL_PREFIX%/}/" --link "$RELEASE_LINK" \
  --maximum-versions 0 "$STAGING"
mkdir -p "$(dirname "$APPCAST_PATH")"
cp "$STAGING/appcast.xml" "$APPCAST_PATH"
