#!/usr/bin/env bash
# Build, sign, notarize, staple and zip the app for distribution.
#
# Usage:
#   scripts/release.sh sign-only   # build + sign + verify, no Apple round trip
#   scripts/release.sh full        # sign + notarize + staple + zip
#
# Needs a Developer ID Application certificate in the keychain and a notarytool
# keychain profile. Set SIGN_IDENTITY and NOTARY_PROFILE to your own.

set -euo pipefail
cd "$(dirname "$0")/.."

MODE="${1:-}"
case "$MODE" in
  sign-only|full) ;;
  *) echo "usage: scripts/release.sh sign-only|full" >&2; exit 2 ;;
esac

APP="build/LidRelay.app"
IDENTITY="${SIGN_IDENTITY:?set SIGN_IDENTITY to your Developer ID Application identity}"
PROFILE="${NOTARY_PROFILE:-lidrelay-notary}"
ENTITLEMENTS="Resources/entitlements.plist"
EXECUTABLES=("$APP/Contents/Helpers/blueutil" "$APP/Contents/MacOS/LidRelay")
NOTICES=("$APP/Contents/Resources/LICENSE.txt" "$APP/Contents/Resources/blueutil-LICENSE.txt")

echo "==> Building"
make app
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
MIN_MACOS="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$APP/Contents/Info.plist")"
ZIP="build/LidRelay-${VERSION}-mac.zip"
STAGING_ZIP="build/LidRelay-${VERSION}-unnotarized.zip"

echo "==> Checking what is in the bundle"
for file in "${EXECUTABLES[@]}" "${NOTICES[@]}"; do
  [ -s "$file" ] || { echo "missing from the bundle: $file" >&2; exit 1; }
done
for bin in "${EXECUTABLES[@]}"; do
  archs="$(lipo -archs "$bin")"
  for arch in arm64 x86_64; do
    case " $archs " in *" $arch "*) ;; *) echo "$bin lacks $arch (has: $archs)" >&2; exit 1 ;; esac
  done
  # Every slice must run on the oldest macOS the Info.plist promises. A probe that reads nothing is a failure, not a pass.
  versions="$(vtool -show-build "$bin" | awk '$1 == "minos" { print $2 }')"
  if [ "$(printf '%s\n' "$versions" | grep -c .)" -ne 2 ]; then
    echo "could not read a minimum macOS for both slices of $bin" >&2; exit 1
  fi
  for minos in $versions; do
    if [ "$(printf '%s\n%s\n' "$minos" "$MIN_MACOS" | sort -V | tail -n 1)" != "$MIN_MACOS" ]; then
      echo "$bin needs macOS $minos, but Info.plist promises $MIN_MACOS" >&2; exit 1
    fi
  done
done

echo "==> Signing with hardened runtime (inner binaries first, then the bundle)"
for bin in "${EXECUTABLES[@]}"; do
  codesign --force --options runtime --timestamp \
    --entitlements "$ENTITLEMENTS" --sign "$IDENTITY" "$bin"
done
codesign --force --options runtime --timestamp \
  --entitlements "$ENTITLEMENTS" --sign "$IDENTITY" "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"

rm -f "$STAGING_ZIP"
ditto -c -k --keepParent "$APP" "$STAGING_ZIP"

if [ "$MODE" = "sign-only" ]; then
  # Signed but not notarized: Gatekeeper still rejects a downloaded copy.
  codesign -dvv "$APP" 2>&1 | grep -E "Authority|TeamIdentifier|Runtime" || true
  echo "signed, NOT notarized, do not distribute: $STAGING_ZIP"
  exit 0
fi

echo "==> Notarizing (waits for Apple)"
xcrun notarytool submit "$STAGING_ZIP" --keychain-profile "$PROFILE" --wait

echo "==> Stapling the app (a zip cannot be stapled)"
xcrun stapler staple "$APP"

echo "==> Verifying like Gatekeeper"
xcrun stapler validate "$APP"
spctl --assess --type exec --verbose=2 "$APP"

# The distributable zip is replaced only once every check above has passed, and in one move.
rm -f "$STAGING_ZIP"
ditto -c -k --keepParent "$APP" "$ZIP.tmp"
mv -f "$ZIP.tmp" "$ZIP"

echo
echo "artifact: $ZIP"
echo "version:  $VERSION"
echo "macOS:    $MIN_MACOS or later, $(lipo -archs "$APP/Contents/MacOS/LidRelay")"
echo "sha256:   $(shasum -a 256 "$ZIP" | awk '{print $1}')"
