#!/bin/zsh
# Builds a notarized, stapled EspansoUI.app and DMG in build/release/.
# Needs a "Developer ID Application" certificate in the keychain and notary credentials
# saved with: xcrun notarytool store-credentials EspansoUI-notary ...
# Usage: TEAM_ID=XXXXXXXXXX scripts/release.sh   (SIGNING_IDENTITY overrides the certificate)
set -euo pipefail

cd "${0:A:h}/.."
PROFILE="${NOTARY_PROFILE:-EspansoUI-notary}"
TEAM_ID="${TEAM_ID:?Set TEAM_ID to your Apple Developer team ID}"
# Defaults to the keychain's Developer ID Application certificate for TEAM_ID.
IDENTITY="${SIGNING_IDENTITY:-$(security find-identity -v -p codesigning \
    | grep -o "\"Developer ID Application: .*($TEAM_ID)\"" | head -n 1 | tr -d '"')}"
[[ -n "$IDENTITY" ]] || { echo "No Developer ID Application certificate found for team $TEAM_ID" >&2; exit 1; }
OUT="build/release"
ARCHIVE="$OUT/EspansoUI.xcarchive"
EXPORT="$OUT/export"
APP="$EXPORT/EspansoUI.app"

rm -rf "$OUT"
mkdir -p "$OUT"

echo "==> Archiving"
xcodebuild -project EspansoUI.xcodeproj -scheme EspansoUI -configuration Release \
    -destination 'generic/platform=macOS' -archivePath "$ARCHIVE" archive -quiet

echo "==> Exporting with Developer ID"
cat > "$OUT/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key><string>developer-id</string>
    <key>teamID</key><string>$TEAM_ID</string>
    <key>signingStyle</key><string>automatic</string>
</dict>
</plist>
PLIST
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$EXPORT" \
    -exportOptionsPlist "$OUT/ExportOptions.plist" -quiet

VERSION=$(defaults read "$PWD/$APP/Contents/Info.plist" CFBundleShortVersionString)
BUILD=$(defaults read "$PWD/$APP/Contents/Info.plist" CFBundleVersion)
DMG="$OUT/EspansoUI-$VERSION.dmg"
echo "==> Version $VERSION ($BUILD)"
codesign --verify --deep --strict "$APP"

echo "==> Notarizing the app"
ditto -c -k --keepParent "$APP" "$OUT/EspansoUI.zip"
xcrun notarytool submit "$OUT/EspansoUI.zip" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$APP"
rm "$OUT/EspansoUI.zip"

echo "==> Building the DMG"
STAGING="$OUT/dmg"
mkdir -p "$STAGING"
ditto "$APP" "$STAGING/EspansoUI.app"
ln -s /Applications "$STAGING/Applications"
hdiutil create -volname "EspansoUI $VERSION" -srcfolder "$STAGING" -format UDZO -quiet "$DMG"
rm -rf "$STAGING"
codesign --sign "$IDENTITY" --timestamp "$DMG"

echo "==> Notarizing the DMG"
xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$DMG"

echo "==> Checking Gatekeeper"
spctl --assess --type execute --verbose "$APP"
spctl --assess --type open --context context:primary-signature --verbose "$DMG"

echo "Done: $DMG"
