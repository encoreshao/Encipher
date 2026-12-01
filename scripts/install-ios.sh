#!/bin/sh
# Builds Encipher for a connected iPhone and installs it. Pass a device name or UDID to pick one;
# otherwise the first connected physical iPhone is used.
set -e
cd "$(dirname "$0")/.."

DEVICE="$1"
if [ -z "$DEVICE" ]; then
  DEVICE=$(xcrun devicectl list devices 2>/dev/null | awk '/(connected|available)/ && /physical/ { for (i = 1; i <= NF; i++) if ($i ~ /^[0-9A-F]{8}-[0-9A-F]{16}$/) { print $i; exit } }')
fi
if [ -z "$DEVICE" ]; then
  echo "No connected iPhone. Connect it with a cable (or on the same Wi-Fi after pairing) and unlock it." >&2
  exit 1
fi

xcodegen generate -q
xcodebuild -project Encipher.xcodeproj -scheme Encipher -destination "id=$DEVICE" \
  -derivedDataPath .build/xcode-ios-device -allowProvisioningUpdates -allowProvisioningDeviceRegistration build -quiet
xcrun devicectl device install app --device "$DEVICE" .build/xcode-ios-device/Build/Products/Debug-iphoneos/Encipher.app >/dev/null
echo "Installed on $DEVICE."
