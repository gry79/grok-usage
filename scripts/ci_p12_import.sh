#!/usr/bin/env bash
# Exercise PKCS#12 decoding, the password check, and keychain import.
# Uses a throwaway self-signed certificate. No Apple credentials.
set -euo pipefail

cd "$(dirname "$0")/.."

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "PKCS#12 keychain import is tested on macOS." >&2
  exit 1
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

openssl req -x509 -newkey rsa:2048 \
  -keyout "$work/key.pem" -out "$work/cert.pem" \
  -days 1 -nodes -subj "/CN=Grok Usage CI" >/dev/null 2>&1

# Keychain-compatible encryption. OpenSSL 3's default AES PKCS#12 is not
# always accepted by `security import`.
if ! openssl pkcs12 -export \
  -inkey "$work/key.pem" -in "$work/cert.pem" \
  -out "$work/cert.p12" -passout pass:ci-secret \
  -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg SHA1 >/dev/null 2>&1; then
  openssl pkcs12 -export \
    -inkey "$work/key.pem" -in "$work/cert.pem" \
    -out "$work/cert.p12" -passout pass:ci-secret >/dev/null
fi

b64="$(openssl base64 -A -in "$work/cert.p12" | fold -w 60)"
b64="${b64}"$'\r'

run_preflight() {
  local password="$1"
  local payload="$2"
  local log="$3"
  set +e
  MACOS_CERTIFICATE_P12="$payload" \
    MACOS_CERTIFICATE_PASSWORD="$password" \
    APPLE_TEAM_ID="TESTTEAM" \
    ./scripts/sign_and_notarize.sh preflight >"$log" 2>&1
  local code=$?
  set -e
  return "$code"
}

bad_log="$work/bad-base64.txt"
if run_preflight "ci-secret" 'not base64 !!!' "$bad_log"; then
  echo "Invalid base64 was accepted." >&2
  exit 1
fi
grep -q "not valid base64" "$bad_log"

text_b64="$(printf '%s' 'this is not a certificate' | openssl base64 -A)"
type_log="$work/not-p12.txt"
if run_preflight "ci-secret" "$text_b64" "$type_log"; then
  echo "A non-PKCS#12 payload was accepted." >&2
  exit 1
fi
grep -q "not a PKCS#12 file" "$type_log"

pass_log="$work/bad-password.txt"
if run_preflight "wrong-password" "$b64" "$pass_log"; then
  echo "The wrong password was accepted." >&2
  exit 1
fi
grep -q "wrong password" "$pass_log"

ok_log="$work/ok.txt"
run_preflight "ci-secret" "$b64" "$ok_log"
grep -q "Imported the PKCS#12" "$ok_log"
echo "Throwaway PKCS#12 import succeeded."
