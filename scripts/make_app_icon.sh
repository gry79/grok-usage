#!/usr/bin/env bash
# Refresh the app icon sources.
#
# 1. Writes the Icon Composer layers in App/AppIcon.icon/Assets/ as 1024 PNG
#    files. Icon Composer only draws a small SVG subset, so the mark and the
#    dashed usage ring are rasterized with rsvg-convert instead of shipped as
#    SVG. The background is an opaque dark gradient that reaches the canvas
#    edges. macOS 26 masks that square to the system squircle.
#    icon.json itself is not rewritten.
# 2. Rasterizes Sources/GrokUsage/Resources/AppIcon/AppIcon.svg (the same
#    artwork on the legacy 824px squircle) into AppIcon.icns for macOS 14/15.
#
# Requires rsvg-convert (librsvg) for the PNG and icns step:
#   macOS:  brew install librsvg
#   Debian/Ubuntu: sudo apt-get install librsvg2-bin
#
# On macOS the .icns is packed with iconutil. On other systems this script
# writes a PNG-based .icns itself. ./build.sh copies the committed .icns and
# compiles App/AppIcon.icon with actool when Xcode 26 or newer is installed.
set -euo pipefail

cd "$(dirname "$0")/.."

SVG="Sources/GrokUsage/Resources/AppIcon/AppIcon.svg"
OUT_DIR="Sources/GrokUsage/Resources/AppIcon"
ICONSET="$OUT_DIR/AppIcon.iconset"
ICNS="$OUT_DIR/AppIcon.icns"
ICON_ASSETS="App/AppIcon.icon/Assets"

mkdir -p "$ICON_ASSETS"
python3 - "$ICON_ASSETS" "$OUT_DIR/AppIcon-tahoe-preview.svg" << 'PY'
import sys
from pathlib import Path

assets = Path(sys.argv[1])
preview = Path(sys.argv[2])
mark_a = "M13.2371 21.0407L24.3186 12.8506C24.8619 12.4491 25.6384 12.6057 25.8973 13.2294C27.2597 16.5185 26.651 20.4712 23.9403 23.1851C21.2297 25.8989 17.4581 26.4941 14.0108 25.1386L10.2449 26.8843C15.6463 30.5806 22.2053 29.6665 26.304 25.5601C29.5551 22.3051 30.562 17.8683 29.6205 13.8673L29.629 13.8758C28.2637 7.99809 29.9647 5.64871 33.449 0.844576C33.5314 0.730667 33.6139 0.616757 33.6964 0.5L29.1113 5.09055V5.07631L13.2343 21.0436"
mark_b = "M10.9503 23.0313C7.07343 19.3235 7.74185 13.5853 11.0498 10.2763C13.4959 7.82722 17.5036 6.82767 21.0021 8.2971L24.7595 6.55998C24.0826 6.07017 23.215 5.54334 22.2195 5.17313C17.7198 3.31926 12.3326 4.24192 8.67479 7.90126C5.15635 11.4239 4.0499 16.8403 5.94992 21.4622C7.36924 24.9165 5.04257 27.3598 2.69884 29.826C1.86829 30.7002 1.0349 31.5745 0.36364 32.5L10.9474 23.0341"
# 1024 / 824 maps the old squircle design onto the full Icon Composer canvas.
scale = 1024 / 824

defs = """  <defs>
    <linearGradient id="face" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0%" stop-color="#343436"/>
      <stop offset="42%" stop-color="#232325"/>
      <stop offset="100%" stop-color="#141416"/>
    </linearGradient>
    <radialGradient id="sheen" cx="50%" cy="16%" r="75%">
      <stop offset="0%" stop-color="#ffffff" stop-opacity="0.14"/>
      <stop offset="55%" stop-color="#ffffff" stop-opacity="0"/>
    </radialGradient>
  </defs>"""
background_body = """  <!-- Opaque edge to edge. The system squircle mask clips this; do not inset it. -->
  <rect width="1024" height="1024" fill="url(#face)"/>
  <rect width="1024" height="1024" fill="url(#sheen)"/>"""
foreground_body = f"""  <!-- Grok mark (homarr-labs/dashboard-icons, white) and the usage ring.
       The Grok logo is a trademark of xAI. Transparent outside the artwork. -->
  <g transform="translate(512 512) scale({scale:.8f}) translate(-512 -512)">
    <circle cx="512" cy="512" r="292" fill="none" stroke="#ffffff" stroke-opacity="0.16" stroke-width="64"/>
    <circle cx="512" cy="512" r="292" fill="none" stroke="#1D82F5" stroke-width="64" stroke-dasharray="366.94 1834.69" stroke-dashoffset="0" transform="rotate(-90 512 512)"/>
    <circle cx="512" cy="512" r="292" fill="none" stroke="#9E66F2" stroke-width="64" stroke-dasharray="132.10 1834.69" stroke-dashoffset="-399.96" transform="rotate(-90 512 512)"/>
    <circle cx="512" cy="512" r="292" fill="none" stroke="#F5913D" stroke-width="64" stroke-dasharray="84.40 1834.69" stroke-dashoffset="-565.08" transform="rotate(-90 512 512)"/>
    <circle cx="512" cy="512" r="292" fill="none" stroke="#2EC7B5" stroke-width="64" stroke-dasharray="62.38 1834.69" stroke-dashoffset="-682.50" transform="rotate(-90 512 512)"/>
    <g fill="#ffffff" transform="translate(512 512) scale(10.5) translate(-17.025 -16.5)">
      <path d="{mark_a}"/>
      <path d="{mark_b}"/>
    </g>
  </g>"""

def wrap(body: str) -> str:
    return (
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">\n'
        f"{body}\n</svg>\n"
    )

(assets / "background.svg").write_text(wrap(defs + "\n" + background_body))
(assets / "foreground.svg").write_text(wrap(foreground_body))
preview.write_text(wrap(defs + "\n" + background_body + "\n" + foreground_body))
print(f"Wrote {preview}")
PY

if [[ ! -f "$SVG" ]]; then
  echo "Missing $SVG" >&2
  exit 1
fi
if ! command -v rsvg-convert >/dev/null 2>&1; then
  echo "rsvg-convert is required. Install librsvg (brew install librsvg, or apt-get install librsvg2-bin)." >&2
  exit 1
fi

# Icon Composer does not paint the ring's dashes, strokes, or transforms.
# Bake both layers to opaque-or-transparent PNG before actool sees them.
rsvg-convert -w 1024 -h 1024 "$ICON_ASSETS/background.svg" -o "$ICON_ASSETS/background.png"
rsvg-convert -w 1024 -h 1024 "$ICON_ASSETS/foreground.svg" -o "$ICON_ASSETS/foreground.png"
rm -f "$ICON_ASSETS/background.svg" "$ICON_ASSETS/foreground.svg"
echo "Wrote $ICON_ASSETS/background.png"
echo "Wrote $ICON_ASSETS/foreground.png"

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
rsvg-convert -w 1024 -h 1024 "$OUT_DIR/AppIcon-tahoe-preview.svg" -o "$OUT_DIR/AppIcon-tahoe-preview.png"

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
