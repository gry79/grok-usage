#!/usr/bin/env bash
# Build the Sparkle update zip and appcast.xml for one release.
#
# The app must already be signed. When notarization secrets were set,
# sign_and_notarize.sh has also stapled it. This script then:
#   ditto -c -k --keepParent  ->  dist/GrokUsage-<version>.zip
#   sign_update --ed-key-file ->  EdDSA signature
#   dist/appcast.xml
#
# SPARKLE_ED_PRIVATE_KEY is the file produced by `generate_keys -x`.
# It is written to a mode-0600 temp file and passed as a path. It is never
# printed. sign_update's own error text is discarded because a bad key makes
# that tool echo the key material.
#
# SUPublicEDKey in the built app must already be the real public key.
# The placeholder REPLACE_WITH_SPARKLE_PUBLIC_ED_KEY stops the release.
set -euo pipefail

cd "$(dirname "$0")/.."

if [[ -z "${SPARKLE_ED_PRIVATE_KEY:-}" ]]; then
  echo "SPARKLE_ED_PRIVATE_KEY is not set." >&2
  echo "On a Mac, run Sparkle's generate_keys, export with: generate_keys -x sparkle-ed-private-key" >&2
  echo "Add that file as the GitHub Actions secret SPARKLE_ED_PRIVATE_KEY." >&2
  echo "This script does not print the key." >&2
  exit 1
fi

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "make_sparkle_archive.sh must be run on macOS." >&2
  exit 1
fi

APP="${1:-build/Grok Usage.app}"
if [[ ! -d "$APP" ]]; then
  echo "App not found: $APP" >&2
  echo "Build it first with ./build.sh" >&2
  exit 1
fi

plist="$APP/Contents/Info.plist"
public="$(/usr/libexec/PlistBuddy -c "Print :SUPublicEDKey" "$plist")"
if [[ "$public" == "REPLACE_WITH_SPARKLE_PUBLIC_ED_KEY" || -z "$public" ]]; then
  echo "SUPublicEDKey in the built app is still the placeholder." >&2
  echo "Paste the public key from generate_keys into App/Info.plist, in the string under SUPublicEDKey, then rebuild." >&2
  echo "The private key was not printed." >&2
  exit 1
fi

short="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$plist")"
build="$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$plist")"
if [[ ! "$build" =~ ^[0-9]+(\.[0-9]+)*$ ]]; then
  echo "CFBundleVersion must be period-separated integers so Sparkle can order releases (got ${build})." >&2
  exit 1
fi

safe="$(printf '%s' "$short" | tr -c 'A-Za-z0-9._-' '-')"
if [[ -z "$safe" || "$safe" == "-" ]]; then
  echo "Could not make a zip file name from version '${short}'." >&2
  exit 1
fi

tag="${VERSION:-v${short}}"
tag="${tag#v}"
tag="v${tag}"

sign_update=""
while IFS= read -r candidate; do
  case "$candidate" in
    *old_dsa_scripts*) continue ;;
  esac
  sign_update="$candidate"
  break
done < <(find .build -type f -name sign_update)
if [[ -z "$sign_update" ]]; then
  echo "sign_update was not found under .build. swift build should have fetched Sparkle." >&2
  exit 1
fi
chmod 755 "$sign_update"

mkdir -p dist
zip="dist/GrokUsage-${safe}.zip"
rm -f "$zip" "${zip}.sha256" dist/appcast.xml
ditto -c -k --keepParent "$APP" "$zip"

keyfile="$(mktemp "${TMPDIR:-/tmp}/sparkle-ed-key.XXXXXX")"
chmod 600 "$keyfile"
cleanup() {
  rm -f "$keyfile"
}
trap cleanup EXIT
printf '%s' "$SPARKLE_ED_PRIVATE_KEY" > "$keyfile"

set +e
signature_line="$("$sign_update" --ed-key-file "$keyfile" "$zip" 2>/dev/null)"
status=$?
set -e
if [[ "$status" -ne 0 || -z "$signature_line" ]]; then
  echo "sign_update failed (exit ${status})." >&2
  echo "SPARKLE_ED_PRIVATE_KEY must be the file from generate_keys -x, and it was not printed." >&2
  exit 1
fi

ed_signature="$(printf '%s\n' "$signature_line" | sed -n 's/.*edSignature="\([^"]*\)".*/\1/p')"
length="$(printf '%s\n' "$signature_line" | sed -n 's/.*length="\([0-9][0-9]*\)".*/\1/p')"
bytes="$(wc -c < "$zip" | tr -d ' ')"
if [[ -z "$ed_signature" || -z "$length" ]]; then
  echo "sign_update did not return an edSignature and length. The private key was not printed." >&2
  exit 1
fi
if [[ "$length" != "$bytes" ]]; then
  echo "sign_update length ${length} does not match the zip size ${bytes}." >&2
  exit 1
fi

pubdate="$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')"
SHORT="$short" BUILD="$build" TAG="$tag" ED_SIGNATURE="$ed_signature" LENGTH="$length" PUBDATE="$pubdate" \
  python3 - << 'PY'
import html
import os
from pathlib import Path

short = os.environ["SHORT"]
build = os.environ["BUILD"]
tag = os.environ["TAG"]
signature = os.environ["ED_SIGNATURE"]
length = os.environ["LENGTH"]
pubdate = os.environ["PUBDATE"]
notes = f"https://github.com/gry79/grok-usage/releases/tag/{tag}"
enclosure = f"https://github.com/gry79/grok-usage/releases/download/{tag}/GrokUsage-{short}.zip"

def esc(value: str) -> str:
    return html.escape(value, quote=True)

xml = f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" xmlns:dc="http://purl.org/dc/elements/1.1/">
  <channel>
    <title>Grok Usage</title>
    <link>https://github.com/gry79/grok-usage/releases</link>
    <description>Grok Usage updates</description>
    <language>en</language>
    <item>
      <title>Version {esc(short)}</title>
      <link>{esc(notes)}</link>
      <sparkle:version>{esc(build)}</sparkle:version>
      <sparkle:shortVersionString>{esc(short)}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <sparkle:releaseNotesLink>{esc(notes)}</sparkle:releaseNotesLink>
      <pubDate>{esc(pubdate)}</pubDate>
      <enclosure url="{esc(enclosure)}" length="{esc(length)}" type="application/octet-stream" sparkle:edSignature="{esc(signature)}"/>
    </item>
  </channel>
</rss>
"""
Path("dist/appcast.xml").write_text(xml, encoding="utf-8")
PY

if command -v shasum >/dev/null 2>&1; then
  (cd dist && shasum -a 256 "$(basename "$zip")") > "${zip}.sha256"
else
  (cd dist && sha256sum "$(basename "$zip")") > "${zip}.sha256"
fi

echo "Wrote ${zip}"
echo "Wrote ${zip}.sha256"
echo "Wrote dist/appcast.xml (sparkle:version ${build}, short ${short}, minimumSystemVersion 14.0)"
echo "Enclosure: https://github.com/gry79/grok-usage/releases/download/${tag}/GrokUsage-${safe}.zip"
