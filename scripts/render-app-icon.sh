#!/bin/sh
# Regenerates AppIcon.appiconset from Apps/Shared/BrandMark.swift.
set -e
cd "$(dirname "$0")/.."
ICONSET=Apps/Encipher/Assets.xcassets/AppIcon.appiconset
WORK=$(mktemp -d)
cat Apps/Shared/BrandMark.swift scripts/render-app-icon.swift > "$WORK/main.swift"
swiftc -parse-as-library -o "$WORK/render" "$WORK/main.swift" 2>/dev/null || swiftc -o "$WORK/render" "$WORK/main.swift"
"$WORK/render" "$WORK"
cp "$WORK/icon-ios.png" "$ICONSET/icon-ios.png"
for size in 16 32 128 256 512; do
  sips -z $size $size "$WORK/icon-mac-1024.png" --out "$ICONSET/icon-mac-$size.png" >/dev/null
  double=$((size * 2))
  sips -z $double $double "$WORK/icon-mac-1024.png" --out "$ICONSET/icon-mac-$size@2x.png" >/dev/null
done
rm -rf "$WORK"
