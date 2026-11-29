#!/usr/bin/env bash
# Sign with a Developer ID certificate, then notarize a DMG, when secrets exist.
#
# Usage:
#   ./scripts/sign_and_notarize.sh app "build/Grok Usage.app"
#   ./scripts/sign_and_notarize.sh dmg "dist/GrokUsage-1.2.3.dmg"
#
# Certificate secrets (all three are required to sign):
#   MACOS_CERTIFICATE_P12        base64 of a Developer ID Application .p12
#   MACOS_CERTIFICATE_PASSWORD   password for that .p12
#   APPLE_TEAM_ID                Apple team id
#
# Notarization uses one of these sets. Without them the file stays signed
# and notarytool is skipped:
#   APPLE_ID and APPLE_APP_PASSWORD
#   APPLE_API_KEY_ID, APPLE_API_ISSUER_ID, and APPLE_API_KEY
#     (APPLE_API_KEY is base64 of the AuthKey .p8 file)
#
# When the certificate secrets are absent this script does nothing and exits 0.
# build.sh has already applied an ad-hoc signature in that case.
set -euo pipefail

cd "$(dirname "$0")/.."

mode="${1:-}"
target="${2:-}"
if [[ "$mode" != "app" && "$mode" != "dmg" ]]; then
  echo "Usage: scripts/sign_and_notarize.sh app|dmg <path>" >&2
  exit 1
fi
if [[ -z "$target" || ! -e "$target" ]]; then
  echo "Not found: ${target:-<missing path>}" >&2
  exit 1
fi

if [[ -z "${MACOS_CERTIFICATE_P12:-}" || -z "${MACOS_CERTIFICATE_PASSWORD:-}" || -z "${APPLE_TEAM_ID:-}" ]]; then
  echo "Developer ID secrets are not set. Skipping signing and notarization."
  exit 0
fi

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Developer ID signing requires macOS." >&2
  exit 1
fi

keychain="${RUNNER_TEMP:-/tmp}/grok-usage-signing.keychain-db"
keychain_password="$(openssl rand -base64 32)"
p12="$(mktemp)"
keydir=""
previous_keychain="$(security default-keychain 2>/dev/null | tr -d '" ' || true)"

cleanup() {
  rm -f "$p12"
  if [[ -n "$keydir" ]]; then
    rm -rf "$keydir"
  fi
  security delete-keychain "$keychain" >/dev/null 2>&1 || true
  if [[ -n "$previous_keychain" && -e "$previous_keychain" ]]; then
    security default-keychain -s "$previous_keychain" >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT

openssl base64 -d -A > "$p12" << EOF
${MACOS_CERTIFICATE_P12}
EOF

security create-keychain -p "$keychain_password" "$keychain"
security set-keychain-settings -lut 21600 "$keychain"
security unlock-keychain -p "$keychain_password" "$keychain"
security import "$p12" -k "$keychain" -P "$MACOS_CERTIFICATE_PASSWORD" -T /usr/bin/codesign -T /usr/bin/security >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$keychain_password" "$keychain" >/dev/null
# Keep the login keychain on the search list. Bash 3.2 on macOS has no mapfile.
existing=()
while IFS= read -r line; do
  line="${line//\"/}"
  line="${line#"${line%%[![:space:]]*}"}"
  line="${line%"${line##*[![:space:]]}"}"
  if [[ -n "$line" ]]; then
    existing+=("$line")
  fi
done < <(security list-keychains -d user)
if [[ ${#existing[@]} -eq 0 ]]; then
  security list-keychains -d user -s "$keychain"
else
  security list-keychains -d user -s "$keychain" "${existing[@]}"
fi
security default-keychain -s "$keychain"

identities="$(security find-identity -v -p codesigning "$keychain" | sed -n 's/.*"\(Developer ID Application:[^"]*\)".*/\1/p' || true)"
identity="${identities%%$'\n'*}"
if [[ -z "$identity" ]]; then
  echo "The certificate has no Developer ID Application identity." >&2
  exit 1
fi
echo "Signing with: ${identity}"

if [[ "$mode" == "app" ]]; then
  codesign --force --options runtime --timestamp \
    --entitlements "App/GrokUsage.entitlements" \
    --sign "$identity" \
    "$target"
  codesign --verify --strict --verbose=2 "$target"
  echo "Signed ${target}"
  exit 0
fi

codesign --force --timestamp --sign "$identity" "$target"
codesign --verify --strict --verbose=2 "$target"

if [[ -n "${APPLE_API_KEY_ID:-}" && -n "${APPLE_API_ISSUER_ID:-}" && -n "${APPLE_API_KEY:-}" ]]; then
  keydir="$(mktemp -d)"
  openssl base64 -d -A > "${keydir}/AuthKey_${APPLE_API_KEY_ID}.p8" << EOF
${APPLE_API_KEY}
EOF
  xcrun notarytool submit "$target" \
    --key "${keydir}/AuthKey_${APPLE_API_KEY_ID}.p8" \
    --key-id "$APPLE_API_KEY_ID" \
    --issuer "$APPLE_API_ISSUER_ID" \
    --wait
  xcrun stapler staple "$target"
  echo "Notarized and stapled ${target}"
elif [[ -n "${APPLE_ID:-}" && -n "${APPLE_APP_PASSWORD:-}" ]]; then
  xcrun notarytool submit "$target" \
    --apple-id "$APPLE_ID" \
    --password "$APPLE_APP_PASSWORD" \
    --team-id "$APPLE_TEAM_ID" \
    --wait
  xcrun stapler staple "$target"
  echo "Notarized and stapled ${target}"
else
  echo "Signed ${target}. Notarization secrets are not set, so notarytool was skipped."
fi
