#!/bin/sh
# Install Postcard on your connected iPhone with a free Apple ID. Free builds stop opening after 7 days: run it again.
# Start the server first so the phone can reach it:  cd worker && npm run dev -- --ip 0.0.0.0
# TEAM = your Personal Team ID (Xcode → Settings → Accounts). DEVICE = a devicectl id; defaults to the first connected phone.
set -e
cd "$(dirname "$0")"
TEAM=${TEAM:-7WN3ACZRL9}
DEVICE=${DEVICE:-$(xcrun devicectl list devices | grep available | grep -oE '[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}' | head -1)}
[ -n "$DEVICE" ] || { echo "No iPhone connected (unlocked, trusted, Developer Mode on)."; exit 1; }
xcodegen --quiet --spec free-team.yml
xcodebuild -quiet -project PostcardFree.xcodeproj -scheme Postcard -configuration Debug -destination generic/platform=iOS \
  -derivedDataPath build -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
  DEVELOPMENT_TEAM="$TEAM" BUNDLE_ID="dev.postcard.$TEAM" API_BASE="http://$(scutil --get LocalHostName).local:8787" build
xcrun devicectl device install app --device "$DEVICE" build/Build/Products/Debug-iphoneos/Postcard.app
xcrun devicectl device process launch --device "$DEVICE" "dev.postcard.$TEAM" || echo "Installed. First time? Settings → General → VPN & Device Management → trust your Apple ID, then open Postcard."
