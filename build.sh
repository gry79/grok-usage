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

# Sparkle.framework is copied into Contents/Frameworks. The binary has to look there.
swift build -c release --product GrokUsage \
  -Xlinker -rpath -Xlinker @executable_path/../Frameworks
BIN_DIR="$(swift build -c release --product GrokUsage --show-bin-path \
  -Xlinker -rpath -Xlinker @executable_path/../Frameworks)"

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

embed_sparkle() {
  local framework=""
  while IFS= read -r candidate; do
    framework="$candidate"
    break
  done < <(find .build -type d -path '*/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework')
  if [[ -z "$framework" ]]; then
    echo "Sparkle.framework was not found under .build. swift build should have fetched Sparkle." >&2
    exit 1
  fi
  mkdir -p "$APP/Contents/Frameworks"
  rm -rf "$APP/Contents/Frameworks/Sparkle.framework"
  ditto "$framework" "$APP/Contents/Frameworks/Sparkle.framework"
  echo "Embedded Sparkle.framework"
}

embed_sparkle

if [[ -n "${SPARKLE_PUBLIC_ED_KEY:-}" ]]; then
  /usr/libexec/PlistBuddy -c "Set :SUPublicEDKey ${SPARKLE_PUBLIC_ED_KEY}" "$APP/Contents/Info.plist"
  echo "Applied SPARKLE_PUBLIC_ED_KEY to the built Info.plist"
fi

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
  # Sparkle orders releases by CFBundleVersion (sparkle:version). A tag v1.0.8
  # must produce a greater value than v1.0.7. Plain vX.Y.Z tags already do.
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${build}" "$APP/Contents/Info.plist"
  echo "Version ${short} (${build})"
fi

compile_icon_composer() {
  local resources="$APP/Contents/Resources"
  if ! xcrun --find actool >/dev/null 2>&1; then
    echo "warning: actool was not found. The app will use AppIcon.icns." >&2
    return 0
  fi
  local xcode_major
  xcode_major="$(xcodebuild -version 2>/dev/null | awk 'NR==1 { print $2 }' | cut -d. -f1 || true)"
  if [[ -z "${xcode_major}" || "${xcode_major}" -lt 26 ]]; then
    echo "warning: compiling App/AppIcon.icon needs Xcode 26 or newer. The app will use AppIcon.icns." >&2
    return 0
  fi
  local partial log
  partial="$(mktemp)"
  log="$(mktemp)"
  # actool prints a compilation-results plist on stdout. Keep that out of the
  # build log; stderr still shows real errors, and a failure reprints stdout.
  if ! xcrun actool "App/AppIcon.icon" \
    --compile "$resources" \
    --app-icon AppIcon \
    --enable-on-demand-resources NO \
    --development-region en \
    --target-device mac \
    --platform macosx \
    --minimum-deployment-target 14.0 \
    --output-partial-info-plist "$partial" >"$log"; then
    echo "actool failed:" >&2
    cat "$log" >&2
    rm -f "$partial" "$log"
    exit 1
  fi
  rm -f "$partial" "$log"
  if [[ ! -f "$resources/Assets.car" ]]; then
    echo "actool did not write ${resources}/Assets.car." >&2
    exit 1
  fi
  if /usr/libexec/PlistBuddy -c "Print :CFBundleIconName" "$APP/Contents/Info.plist" >/dev/null 2>&1; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleIconName AppIcon" "$APP/Contents/Info.plist"
  else
    /usr/libexec/PlistBuddy -c "Add :CFBundleIconName string AppIcon" "$APP/Contents/Info.plist"
  fi
  echo "Compiled App/AppIcon.icon into Assets.car"
}

compile_icon_composer
if [[ "${REQUIRE_ACTOOL:-}" == "1" && ! -f "$APP/Contents/Resources/Assets.car" ]]; then
  echo "REQUIRE_ACTOOL=1 but Assets.car was not produced." >&2
  exit 1
fi

# shellcheck source=scripts/sign_sparkle.sh
source "scripts/sign_sparkle.sh"
sign_sparkle_framework "$APP" "-"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
codesign --verify --strict "$APP/Contents/Frameworks/Sparkle.framework"
if ! otool -l "$APP/Contents/MacOS/GrokUsage" | grep -q '@executable_path/../Frameworks'; then
  echo "GrokUsage is missing the Frameworks rpath, so Sparkle.framework will not load." >&2
  exit 1
fi
echo "Built $APP (ad-hoc signature)"
echo "Install with: cp -R \"$APP\" /Applications/"
