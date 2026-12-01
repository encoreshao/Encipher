#!/bin/sh
# Builds Encipher for this Mac and installs it in /Applications without touching the vault.
# The vault lives outside the app; it is also copied aside first, just in case.
set -e
cd "$(dirname "$0")/.."

SIGNED=0
if [ -f Config/Signing.local.xcconfig ] && [ "$1" = "--signed" ]; then SIGNED=1; fi

xcodegen generate -q
if [ "$SIGNED" = 1 ]; then
  xcodebuild -project Encipher.xcodeproj -scheme Encipher -destination 'platform=macOS,arch=arm64' \
    -derivedDataPath .build/xcode-signed -allowProvisioningUpdates -allowProvisioningDeviceRegistration build -quiet
  APP=.build/xcode-signed/Build/Products/Debug/Encipher.app
else
  xcodebuild -project Encipher.xcodeproj -scheme Encipher -destination 'platform=macOS,arch=arm64' \
    -derivedDataPath .build/xcode-mac CODE_SIGNING_ALLOWED=NO build -quiet
  APP=.build/xcode-mac/Build/Products/Debug/Encipher.app
fi

BACKUPS="$HOME/Library/Application Support/Encipher Install Backups"
STAMP=$(date +%Y%m%d-%H%M%S)
for SOURCE in "$HOME/Library/Application Support/Encipher-Debug" "$HOME/Library/Group Containers/"*.com.ekohe.encipher/Vault; do
  if [ -d "$SOURCE" ]; then
    mkdir -p "$BACKUPS/$STAMP"
    ditto "$SOURCE" "$BACKUPS/$STAMP/$(basename "$SOURCE")" || echo "Couldn't back up $SOURCE"
  fi
done
# Keep the ten newest backups.
ls -1d "$BACKUPS"/*/ 2>/dev/null | sort -r | tail -n +11 | while read -r OLD; do rm -rf "$OLD"; done

osascript -e 'tell application id "com.ekohe.encipher" to quit' 2>/dev/null || true
sleep 1
rm -rf /Applications/Encipher.app
ditto "$APP" /Applications/Encipher.app
if [ "$SIGNED" = 0 ]; then codesign --force --deep --sign - /Applications/Encipher.app; fi
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/Encipher.app
open /Applications/Encipher.app
echo "Installed. Vault backup: $BACKUPS/$STAMP"
