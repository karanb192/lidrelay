#!/usr/bin/env bash
# Build, sign, notarize, staple and zip the app for distribution.
#
# Usage:
#   scripts/release.sh sign-only   # build + sign + verify, no Apple round trip
#   scripts/release.sh             # full: sign + notarize + staple + zip
#
# Needs a Developer ID Application certificate in the keychain and a notarytool
# keychain profile. Set SIGN_IDENTITY and NOTARY_PROFILE to your own.

set -euo pipefail
cd "$(dirname "$0")/.."

MODE="${1:-full}"
APP="build/LidRelay.app"
IDENTITY="${SIGN_IDENTITY:?set SIGN_IDENTITY to your Developer ID Application identity}"
PROFILE="${NOTARY_PROFILE:-lidrelay-notary}"
ENTITLEMENTS="Resources/entitlements.plist"

echo "==> Building"
make app
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
ZIP="build/LidRelay-${VERSION}-arm64-mac.zip"

echo "==> Signing with hardened runtime (inner binaries first, then the bundle)"
find "$APP/Contents/Helpers" "$APP/Contents/MacOS" -type f -perm +111 | while read -r bin; do
  codesign --force --options runtime --timestamp \
    --entitlements "$ENTITLEMENTS" --sign "$IDENTITY" "$bin"
done
codesign --force --options runtime --timestamp \
  --entitlements "$ENTITLEMENTS" --sign "$IDENTITY" "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"

echo "==> Zipping"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"

if [ "$MODE" = "sign-only" ]; then
  # Signed but not notarized: Gatekeeper still rejects a downloaded copy.
  codesign -dvv "$APP" 2>&1 | grep -E "Authority|TeamIdentifier|Runtime" || true
  echo "signed: $ZIP  (NOT notarized, do not distribute)"
  exit 0
fi

echo "==> Notarizing (waits for Apple)"
xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait

echo "==> Stapling the app and zipping again (a zip cannot be stapled)"
xcrun stapler staple "$APP"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"

echo "==> Verifying like Gatekeeper"
xcrun stapler validate "$APP"
spctl --assess --type exec --verbose=2 "$APP"

echo
echo "artifact: $ZIP"
echo "version:  $VERSION"
echo "sha256:   $(shasum -a 256 "$ZIP" | awk '{print $1}')"
