#!/bin/sh
# Turns the brand SVGs into the PNGs the app and web use. Run after editing icon.svg or logo*.svg.
# Needs Google Chrome (renders the SVGs, loads Fraunces from Google Fonts) and ImageMagick (brew install imagemagick).
set -e
cd "$(dirname "$0")"
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
TMP=$(mktemp -d)
shot() { # svg (absolute path), width, height, scale, out
  "$CHROME" --headless --disable-gpu --hide-scrollbars --default-background-color=00000000 --force-device-scale-factor="$4" \
    --window-size="$2,$3" --virtual-time-budget=8000 --screenshot="$5" "file://$1" >/dev/null 2>&1
}
flat() { magick "$1" -resize "$2" -background '#23324F' -alpha remove -alpha off "$3"; } # store icons can't be transparent

# App icon (the App Clip uses the same one) and the iMessage icons, square and 4:3.
shot "$PWD/icon.svg" 1024 1024 1 "$TMP/icon.png"
sed 's/viewBox="0 0 1024 1024" width="1024" height="1024"/viewBox="0 128 1024 768" width="1024" height="768"/' icon.svg > "$TMP/wide.svg"
shot "$TMP/wide.svg" 1024 768 1 "$TMP/wide.png"
flat "$TMP/icon.png" 1024x1024 ../ios/App/Assets.xcassets/AppIcon.appiconset/icon.png
M="../ios/Messages/Assets.xcassets/iMessage App Icon.stickersiconset"
for s in 58 87 1024; do flat "$TMP/icon.png" "${s}x${s}" "$M/s$s.png"; done
for wh in 54x40 64x48 81x60 96x72 120x90 180x135 1024x768; do flat "$TMP/wide.png" "$wh!" "$M/w$wh.png"; done

# The logo, light and dark, for the app header and the web.
for f in logo logo-dark; do shot "$PWD/$f.svg" 630 226 2 "$TMP/$f.png"; done
cp "$TMP/logo.png" "$TMP/logo-dark.png" ../ios/Shared/Assets.xcassets/Logo.imageset/
cp "$TMP/logo.png" "$TMP/logo-dark.png" ../worker/public/
sed 's/<rect width="1024" height="1024" fill="#23324F"\/>/<rect width="1024" height="1024" rx="224" fill="#23324F"\/>/' icon.svg > ../worker/public/favicon.svg
echo "Rendered icon, iMessage icons, logo and favicon."
