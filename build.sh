#!/usr/bin/env bash
# Build an ad-hoc signed Grok Usage.app without opening Xcode.
# Run this on macOS 14 or later with the Swift command-line tools installed.
#
# Optional version (a release tag or a plain version):
#   VERSION=v1.2.3 ./build.sh
#   VERSION=1.2.3 BUILD_NUMBER=1.2.3 ./build.sh
# CFBundleShortVersionString becomes the version without a leading "v".
# CFBundleVersion must be period-separated integers. When BUILD_NUMBER is
# omitted, it is derived from the version by turning other characters into dots.
set -euo pipefail

cd "$(dirname "$0")"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "build.sh produces a macOS .app and must be run on macOS." >&2
  echo "On this machine, run: swift test" >&2
  exit 1
fi

swift build -c release --product GrokUsage
BIN_DIR="$(swift build -c release --show-bin-path)"

APP="build/Grok Usage.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/en.lproj"

cp "$BIN_DIR/GrokUsage" "$APP/Contents/MacOS/GrokUsage"
cp "App/Info.plist" "$APP/Contents/Info.plist"
cp "Sources/GrokUsage/Resources/GrokMark.pdf" "$APP/Contents/Resources/GrokMark.pdf"
cp "Sources/GrokUsage/Resources/AppIcon/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
python3 scripts/xcstrings_to_strings.py \
  "Sources/GrokUsage/Resources/Localizable.xcstrings" \
  "$APP/Contents/Resources/en.lproj/Localizable.strings"
chmod 755 "$APP/Contents/MacOS/GrokUsage"

if [[ -n "${VERSION:-}" ]]; then
  short="${VERSION#v}"
  short="${short%%+*}"
  if [[ ! "$short" =~ ^[0-9A-Za-z][0-9A-Za-z.+-]*$ ]]; then
    echo "VERSION must look like 1.2.3 or v1.2.3 (got ${VERSION})." >&2
    exit 1
  fi
  build="${BUILD_NUMBER:-}"
  if [[ -z "$build" ]]; then
    build="$(printf '%s' "$short" | sed -E 's/[^0-9]+/./g; s/\.+/./g; s/^\.//; s/\.$//')"
  fi
  if [[ ! "$build" =~ ^[0-9]+(\.[0-9]+)*$ ]]; then
    echo "CFBundleVersion must be period-separated integers (got ${build})." >&2
    exit 1
  fi
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${short}" "$APP/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${build}" "$APP/Contents/Info.plist"
  echo "Version ${short} (${build})"
fi

codesign --force --sign - "$APP"
echo "Built $APP (ad-hoc signature)"
echo "Install with: cp -R \"$APP\" /Applications/"
