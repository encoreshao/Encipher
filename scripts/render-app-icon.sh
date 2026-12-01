#!/bin/sh
# Regenerates the app icons from Apps/Shared/BrandMark.swift: AppIcon.icon (Icon Composer, with
# light, dark and tinted looks) and AppIcon.appiconset, which older systems use.
set -e
cd "$(dirname "$0")/.."
ICONSET=Apps/Encipher/Assets.xcassets/AppIcon.appiconset
ICON=Apps/Encipher/AppIcon.icon
WORK=$(mktemp -d)
cat Apps/Shared/BrandMark.swift scripts/render-app-icon.swift > "$WORK/main.swift"
swiftc -parse-as-library -o "$WORK/render" "$WORK/main.swift" 2>/dev/null || swiftc -o "$WORK/render" "$WORK/main.swift"
"$WORK/render" "$WORK"
cp "$WORK/icon-ios.png" "$ICONSET/icon-ios.png"
cp "$WORK/glyph.png" "$ICONSET/icon-ios-dark.png"
cp "$WORK/glyph-tinted.png" "$ICONSET/icon-ios-tinted.png"
mkdir -p "$ICON/Assets"
cp "$WORK/glyph.png" "$ICON/Assets/glyph.png"
for size in 16 32 128 256 512; do
  sips -z $size $size "$WORK/icon-mac-1024.png" --out "$ICONSET/icon-mac-$size.png" >/dev/null
  double=$((size * 2))
  sips -z $double $double "$WORK/icon-mac-1024.png" --out "$ICONSET/icon-mac-$size@2x.png" >/dev/null
done
rm -rf "$WORK"
