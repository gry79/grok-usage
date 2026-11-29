#!/usr/bin/env bash
# Build an ad-hoc signed Grok Usage.app without opening Xcode.
# Run this on macOS 14 or later with the Swift command-line tools installed.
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

codesign --force --sign - "$APP"
echo "Built $APP"
echo "Install with: cp -R \"$APP\" /Applications/"
