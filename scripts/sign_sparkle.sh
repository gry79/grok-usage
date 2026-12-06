#!/usr/bin/env bash
# Re-sign Sparkle.framework from the inside out.
#
# Sparkle ships XPC services, Autoupdate, and Updater.app inside the framework.
# `codesign --deep` re-signs those helpers incorrectly and notarization then fails.
# Sign the deepest bundles first, then the framework. The caller signs the app
# afterwards, without --deep.
#
# Downloader.xpc keeps the entitlements Sparkle embedded (Sparkle 2.6 and later).
# The other helpers are re-signed without preserving entitlements, which drops a
# leftover get-task-allow entitlement on older Sparkle builds.
#
# Usage (sourced, not executed):
#   sign_sparkle_framework "/path/Grok Usage.app" "Developer ID Application: Example (TEAMID)"
#   sign_sparkle_framework "/path/Grok Usage.app" "-"
#
# "-" is an ad-hoc signature and skips the secure timestamp. Any other identity
# is signed with the hardened runtime and a timestamp.

sign_sparkle_framework() {
  local app="$1"
  local identity="$2"
  local fw="${app}/Contents/Frameworks/Sparkle.framework"
  local version="${fw}/Versions/B"
  if [[ ! -d "$version" ]]; then
    echo "Sparkle.framework is missing at ${fw}." >&2
    return 1
  fi
  local -a common=(--force --sign "$identity" --options runtime)
  if [[ "$identity" != "-" ]]; then
    common+=(--timestamp)
  fi
  codesign "${common[@]}" "${version}/XPCServices/Installer.xpc"
  codesign "${common[@]}" --preserve-metadata=entitlements "${version}/XPCServices/Downloader.xpc"
  codesign "${common[@]}" "${version}/Autoupdate"
  codesign "${common[@]}" "${version}/Updater.app"
  codesign "${common[@]}" "$fw"
}
