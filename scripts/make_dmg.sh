#!/usr/bin/env bash
# Package Grok Usage.app into a compressed DMG with an Applications symlink.
#
# Usage:
#   ./scripts/make_dmg.sh [path-to-app]
#
# The default app path is build/Grok Usage.app. The version in the file name
# comes from VERSION (a tag such as v1.2.3 is accepted) or, if that is unset,
# from CFBundleShortVersionString inside the app.
#
# Writes:
#   dist/GrokUsage-<version>.dmg
#   dist/GrokUsage-<version>.dmg.sha256
#
# hdiutil is part of macOS. On any other system the script still builds the
# staging folder (the app plus the Applications symlink) and then stops.
set -euo pipefail

cd "$(dirname "$0")/.."

APP="${1:-build/Grok Usage.app}"
if [[ ! -d "$APP" ]]; then
  echo "App not found: $APP" >&2
  echo "Build it first with ./build.sh" >&2
  exit 1
fi

version="${VERSION:-}"
if [[ -z "$version" ]]; then
  plist="$APP/Contents/Info.plist"
  if [[ ! -f "$plist" ]]; then
    echo "No Info.plist at $plist and VERSION is unset." >&2
    exit 1
  fi
  if [[ "$(uname -s)" == "Darwin" ]]; then
    version="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$plist")"
  else
    version="$(python3 - "$plist" << 'PY'
import plistlib
import sys

with open(sys.argv[1], "rb") as handle:
    print(plistlib.load(handle)["CFBundleShortVersionString"])
PY
)"
  fi
fi
version="${version#v}"
version="${version%%+*}"
safe="$(printf '%s' "$version" | tr -c 'A-Za-z0-9._-' '-')"
if [[ -z "$safe" || "$safe" == "-" ]]; then
  echo "Could not make a DMG file name from version '${version}'." >&2
  exit 1
fi

stage="$(mktemp -d)"
cleanup() {
  rm -rf "$stage"
}
trap cleanup EXIT

rm -rf "$stage/Grok Usage.app"
# ditto keeps a Developer ID signature intact. cp is the fallback off macOS.
if command -v ditto >/dev/null 2>&1; then
  ditto "$APP" "$stage/Grok Usage.app"
else
  cp -R "$APP" "$stage/Grok Usage.app"
fi
ln -s /Applications "$stage/Applications"

echo "Staging:"
ls -l "$stage"

mkdir -p dist
dmg="dist/GrokUsage-${safe}.dmg"
rm -f "$dmg" "${dmg}.sha256"

if ! command -v hdiutil >/dev/null 2>&1; then
  echo "hdiutil is not available. The DMG is created on macOS." >&2
  echo "Would write ${dmg}" >&2
  exit 2
fi

hdiutil create \
  -volname "Grok Usage" \
  -srcfolder "$stage" \
  -ov \
  -format UDZO \
  "$dmg"

if command -v shasum >/dev/null 2>&1; then
  (cd dist && shasum -a 256 "$(basename "$dmg")") > "${dmg}.sha256"
else
  (cd dist && sha256sum "$(basename "$dmg")") > "${dmg}.sha256"
fi

echo "Wrote ${dmg}"
echo "Wrote ${dmg}.sha256"
