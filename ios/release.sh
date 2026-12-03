#!/bin/sh
# Archive a Release build and upload it to App Store Connect (it shows up in TestFlight).
# The app must exist in App Store Connect first. Build number = commit count, so it always goes up.
set -e
cd "$(dirname "$0")"
if grep -q "postcard.example\|hello@example.com" project.yml App/Settings.swift; then
  echo "Set POSTCARD_DOMAIN in project.yml and the contact address in App/Settings.swift first."; exit 1
fi
xcodegen --quiet
xcodebuild archive -quiet -project Postcard.xcodeproj -scheme Postcard -configuration Release -destination generic/platform=iOS \
  -archivePath build/Postcard.xcarchive -allowProvisioningUpdates CURRENT_PROJECT_VERSION="$(git rev-list --count HEAD)"
xcodebuild -exportArchive -archivePath build/Postcard.xcarchive -exportOptionsPlist ExportOptions.plist \
  -exportPath build/export -allowProvisioningUpdates
