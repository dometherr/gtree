#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p Resources .gtree/icon.iconset .gtree/swift-cache
xcrun swiftc -module-cache-path "$PWD/.gtree/swift-cache" -framework AppKit scripts/create-icon.swift -o .gtree/create-icon
.gtree/create-icon Resources/AppIcon.png
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" Resources/AppIcon.png --out ".gtree/icon.iconset/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  sips -z "$double" "$double" Resources/AppIcon.png --out ".gtree/icon.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
python3 - <<'ICON'
from pathlib import Path
from struct import pack
icons = Path(".gtree/icon.iconset")
types = {
    "icp4": "icon_16x16.png", "icp5": "icon_32x32.png", "icp6": "icon_32x32@2x.png",
    "ic07": "icon_128x128.png", "ic08": "icon_256x256.png", "ic09": "icon_512x512.png",
    "ic10": "icon_512x512@2x.png", "ic11": "icon_16x16@2x.png", "ic12": "icon_32x32@2x.png",
    "ic13": "icon_128x128@2x.png", "ic14": "icon_256x256@2x.png"
}
chunks = []
for code, filename in types.items():
    image = (icons / filename).read_bytes()
    chunks.append(code.encode("ascii") + pack(">I", len(image) + 8) + image)
contents = b"".join(chunks)
Path("Resources/AppIcon.icns").write_bytes(b"icns" + pack(">I", len(contents) + 8) + contents)
ICON
