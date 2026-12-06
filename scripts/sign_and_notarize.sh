#!/usr/bin/env bash
# Sign with a Developer ID certificate, then notarize, when secrets exist.
#
# Usage:
#   ./scripts/sign_and_notarize.sh app "build/Grok Usage.app"
#   ./scripts/sign_and_notarize.sh dmg "dist/GrokUsage-1.2.3.dmg"
#   ./scripts/sign_and_notarize.sh preflight
#
# app mode signs Sparkle.framework from the inside out (XPC services, Autoupdate,
# Updater.app, then the framework, then the app). It does not use codesign --deep.
# When notarization secrets are set, the app is zipped for notarytool and the
# ticket is stapled onto the .app so a later ditto zip keeps the staple.
#
# preflight decodes the .p12, checks the password, and imports it. It does
# not require a Developer ID Application identity, so CI can use a throwaway
# certificate. app and dmg still require that identity.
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
if [[ "$mode" == "preflight" ]]; then
  target=""
elif [[ "$mode" != "app" && "$mode" != "dmg" ]]; then
  echo "Usage: scripts/sign_and_notarize.sh app|dmg <path>" >&2
  echo "       scripts/sign_and_notarize.sh preflight" >&2
  exit 1
elif [[ -z "$target" || ! -e "$target" ]]; then
  echo "Not found: ${target:-<missing path>}" >&2
  exit 1
fi

if [[ -z "${MACOS_CERTIFICATE_P12:-}" || -z "${MACOS_CERTIFICATE_PASSWORD:-}" || -z "${APPLE_TEAM_ID:-}" ]]; then
  echo "Developer ID secrets are not set. Skipping signing and notarization."
  exit 0
fi

workdir="$(mktemp -d)"
p12="$workdir/cert.p12"
keychain="${RUNNER_TEMP:-/tmp}/grok-usage-signing.keychain-db"
keychain_password="$(openssl rand -base64 32)"
keydir=""
previous_keychain=""

cleanup() {
  rm -rf "$workdir"
  if [[ -n "$keydir" ]]; then
    rm -rf "$keydir"
  fi
  if [[ "$(uname -s)" == "Darwin" ]]; then
    security delete-keychain "$keychain" >/dev/null 2>&1 || true
    if [[ -n "$previous_keychain" && -e "$previous_keychain" ]]; then
      security default-keychain -s "$previous_keychain" >/dev/null 2>&1 || true
    fi
  fi
}
trap cleanup EXIT

# Drop the spaces and line breaks a one-line base64 secret can pick up.
cleaned_p12="$(printf '%s' "$MACOS_CERTIFICATE_P12" | tr -d '[:space:]')"
if [[ -z "$cleaned_p12" ]]; then
  echo "The MACOS_CERTIFICATE_P12 secret is not valid base64." >&2
  exit 1
fi
if ! printf '%s' "$cleaned_p12" | openssl base64 -d -A > "$p12" 2>/dev/null; then
  echo "The MACOS_CERTIFICATE_P12 secret is not valid base64." >&2
  exit 1
fi
if [[ ! -s "$p12" ]]; then
  echo "The MACOS_CERTIFICATE_P12 secret is not valid base64." >&2
  exit 1
fi

pkcs12_error="$(mktemp)"
pkcs12_ok=0
if openssl pkcs12 -in "$p12" -noout -passin env:MACOS_CERTIFICATE_PASSWORD >/dev/null 2>"$pkcs12_error"; then
  pkcs12_ok=1
elif openssl pkcs12 -in "$p12" -noout -legacy -passin env:MACOS_CERTIFICATE_PASSWORD >/dev/null 2>>"$pkcs12_error"; then
  pkcs12_ok=1
fi
if [[ "$pkcs12_ok" -ne 1 ]]; then
  if grep -Eiq 'invalid password|mac verify error|bad decrypt' "$pkcs12_error"; then
    echo "MACOS_CERTIFICATE_PASSWORD is the wrong password for the .p12." >&2
  else
    echo "MACOS_CERTIFICATE_P12 is not a PKCS#12 file. Export a .p12 from Keychain Access that includes the certificate and its private key, then base64-encode that file." >&2
  fi
  rm -f "$pkcs12_error"
  exit 1
fi
rm -f "$pkcs12_error"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Developer ID signing requires macOS." >&2
  exit 1
fi

previous_keychain="$(security default-keychain 2>/dev/null | tr -d '" ' || true)"
security create-keychain -p "$keychain_password" "$keychain"
security set-keychain-settings -lut 21600 "$keychain"
security unlock-keychain -p "$keychain_password" "$keychain"
# -f pkcs12 is required. Without it, security guesses from the filename and
# reports "Unknown format in import" for a file that has no extension.
security import "$p12" -k "$keychain" -f pkcs12 -t agg -P "$MACOS_CERTIFICATE_PASSWORD" -T /usr/bin/codesign -T /usr/bin/security >/dev/null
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
if [[ "$mode" == "preflight" ]]; then
  echo "Imported the PKCS#12 into a temporary keychain."
  exit 0
fi

if [[ -z "$identity" ]]; then
  echo "The .p12 imported, but it has no Developer ID Application identity. Export the certificate from Keychain Access together with its private key." >&2
  exit 1
fi
echo "Signing with: ${identity}"

# shellcheck source=scripts/sign_sparkle.sh
source "scripts/sign_sparkle.sh"

verify_sparkle() {
  local app="$1"
  local fw="${app}/Contents/Frameworks/Sparkle.framework"
  local version="${fw}/Versions/B"
  codesign --verify --strict "$app"
  codesign --verify --strict "$fw"
  codesign --verify --strict "${version}/XPCServices/Installer.xpc"
  codesign --verify --strict "${version}/XPCServices/Downloader.xpc"
  codesign --verify --strict "${version}/Autoupdate"
  codesign --verify --strict "${version}/Updater.app"
}

notarize_and_staple() {
  local target="$1"
  local submit="$target"
  local tmp=""
  if [[ -d "$target" ]]; then
    tmp="$(mktemp -d)"
    submit="${tmp}/notarize.zip"
    ditto -c -k --keepParent "$target" "$submit"
  fi
  if [[ -n "${APPLE_API_KEY_ID:-}" && -n "${APPLE_API_ISSUER_ID:-}" && -n "${APPLE_API_KEY:-}" ]]; then
    local keydir
    keydir="$(mktemp -d)"
    openssl base64 -d -A > "${keydir}/AuthKey_${APPLE_API_KEY_ID}.p8" << EOF
${APPLE_API_KEY}
EOF
    xcrun notarytool submit "$submit" \
      --key "${keydir}/AuthKey_${APPLE_API_KEY_ID}.p8" \
      --key-id "$APPLE_API_KEY_ID" \
      --issuer "$APPLE_API_ISSUER_ID" \
      --wait
    rm -rf "$keydir"
    xcrun stapler staple "$target"
    echo "Notarized and stapled ${target}"
  elif [[ -n "${APPLE_ID:-}" && -n "${APPLE_APP_PASSWORD:-}" ]]; then
    xcrun notarytool submit "$submit" \
      --apple-id "$APPLE_ID" \
      --password "$APPLE_APP_PASSWORD" \
      --team-id "$APPLE_TEAM_ID" \
      --wait
    xcrun stapler staple "$target"
    echo "Notarized and stapled ${target}"
  else
    echo "Signed ${target}. Notarization secrets are not set, so notarytool was skipped."
  fi
  if [[ -n "$tmp" ]]; then
    rm -rf "$tmp"
  fi
}

if [[ "$mode" == "app" ]]; then
  sign_sparkle_framework "$target" "$identity"
  codesign --force --options runtime --timestamp \
    --entitlements "App/GrokUsage.entitlements" \
    --sign "$identity" \
    "$target"
  verify_sparkle "$target"
  echo "Signed ${target} (Sparkle signed inside out, hardened runtime, no --deep)"
  notarize_and_staple "$target"
  exit 0
fi

codesign --force --timestamp --sign "$identity" "$target"
codesign --verify --strict --verbose=2 "$target"
notarize_and_staple "$target"
