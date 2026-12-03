#!/bin/sh
# Archive a Release build and upload it to App Store Connect (it shows up in TestFlight).
# The app must exist in App Store Connect first. Build number = commit count, so it always goes up.
set -e
cd "$(dirname "$0")"
if grep -q "postcard.example\|example.com\|OPERATOR" project.yml App/Settings.swift ../worker/public/*.html ../worker/wrangler.jsonc; then
  echo "Fill in POSTCARD_DOMAIN, the contact address and who runs it (OPERATOR) first:"
  grep -ln "postcard.example\|example.com\|OPERATOR" project.yml App/Settings.swift ../worker/public/*.html ../worker/wrangler.jsonc; exit 1
fi
DOMAIN=$(awk '/POSTCARD_DOMAIN:/ {print $2}' project.yml)
curl -sf -o /dev/null "https://$DOMAIN/.well-known/apple-app-site-association" || { echo "https://$DOMAIN isn't serving the Worker yet. Deploy it first."; exit 1; }
xcodegen --quiet
xcodebuild archive -quiet -project Postcard.xcodeproj -scheme Postcard -configuration Release -destination generic/platform=iOS \
  -archivePath build/Postcard.xcarchive -allowProvisioningUpdates CURRENT_PROJECT_VERSION="$(git rev-list --count HEAD)"
xcodebuild -exportArchive -archivePath build/Postcard.xcarchive -exportOptionsPlist ExportOptions.plist \
  -exportPath build/export -allowProvisioningUpdates
