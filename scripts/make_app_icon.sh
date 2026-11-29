#!/usr/bin/env bash
# Rasterize Sources/GrokUsage/Resources/AppIcon/AppIcon.svg into the macOS icon set.
#
# Requires rsvg-convert (librsvg):
#   macOS:  brew install librsvg
#   Debian/Ubuntu: sudo apt-get install librsvg2-bin
#
# On macOS the .icns is packed with iconutil. On other systems this script
# writes a PNG-based .icns itself, which Finder accepts. ./build.sh copies the
# committed .icns and does not need these tools.
set -euo pipefail

cd "$(dirname "$0")/.."

SVG="Sources/GrokUsage/Resources/AppIcon/AppIcon.svg"
OUT_DIR="Sources/GrokUsage/Resources/AppIcon"
ICONSET="$OUT_DIR/AppIcon.iconset"
ICNS="$OUT_DIR/AppIcon.icns"

if [[ ! -f "$SVG" ]]; then
  echo "Missing $SVG" >&2
  exit 1
fi
if ! command -v rsvg-convert >/dev/null 2>&1; then
  echo "rsvg-convert is required. Install librsvg (brew install librsvg, or apt-get install librsvg2-bin)." >&2
  exit 1
fi

rm -rf "$ICONSET"
mkdir -p "$ICONSET"

render() {
  local size="$1"
  local dest="$2"
  rsvg-convert -w "$size" -h "$size" "$SVG" -o "$dest"
}

render 16   "$ICONSET/icon_16x16.png"
render 32   "$ICONSET/icon_16x16@2x.png"
render 32   "$ICONSET/icon_32x32.png"
render 64   "$ICONSET/icon_32x32@2x.png"
render 128  "$ICONSET/icon_128x128.png"
render 256  "$ICONSET/icon_128x128@2x.png"
render 256  "$ICONSET/icon_256x256.png"
render 512  "$ICONSET/icon_256x256@2x.png"
render 512  "$ICONSET/icon_512x512.png"
render 1024 "$ICONSET/icon_512x512@2x.png"
cp "$ICONSET/icon_512x512@2x.png" "$OUT_DIR/AppIcon-preview.png"

if command -v iconutil >/dev/null 2>&1; then
  iconutil -c icns "$ICONSET" -o "$ICNS"
else
  python3 - "$ICONSET" "$ICNS" << 'PY'
import struct, sys
from pathlib import Path
iconset, dest = Path(sys.argv[1]), Path(sys.argv[2])
# OSType, pixel size. @2x slots share pixels with the matching 1x file.
pairs = [
    ("icp4", "icon_16x16.png"),
    ("ic11", "icon_16x16@2x.png"),
    ("icp5", "icon_32x32.png"),
    ("ic12", "icon_32x32@2x.png"),
    ("icp6", "icon_32x32@2x.png"),
    ("ic07", "icon_128x128.png"),
    ("ic13", "icon_128x128@2x.png"),
    ("ic08", "icon_256x256.png"),
    ("ic14", "icon_256x256@2x.png"),
    ("ic09", "icon_512x512.png"),
    ("ic10", "icon_512x512@2x.png"),
]
chunks = []
for ostype, name in pairs:
    data = (iconset / name).read_bytes()
    if not data.startswith(b"\x89PNG"):
        raise SystemExit(f"{name} is not a PNG")
    chunks.append(ostype.encode("ascii") + struct.pack(">I", len(data) + 8) + data)
body = b"".join(chunks)
dest.write_bytes(b"icns" + struct.pack(">I", len(body) + 8) + body)
print(f"Wrote {dest} ({dest.stat().st_size} bytes) without iconutil")
PY
fi

echo "Wrote $ICNS"
echo "Preview: $OUT_DIR/AppIcon-preview.png"
