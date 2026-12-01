#!/bin/bash
# Regenerates assets/icon.png and assets/AppIcon.icns from assets/icon.svg.
set -euo pipefail
cd "$(dirname "$0")"
swift make-icon.swift icon.svg icon.png
SET=$(mktemp -d)/AppIcon.iconset
mkdir "$SET"
for s in 16 32 128 256 512; do
  sips -z $s $s icon.png --out "$SET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) icon.png --out "$SET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$SET" -o AppIcon.icns
rm -rf "$(dirname "$SET")"
echo "Wrote assets/icon.png and assets/AppIcon.icns"
