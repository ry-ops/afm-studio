#!/usr/bin/env bash
# Builds the signed, notarized zip for a GitHub release. It doesn't tag, upload or publish anything.
#
#   bash scripts/release.sh            build, sign, notarize, staple and zip into ./build
#   bash scripts/release.sh --check    only check that this Mac is set up for it
#
# Set up once:
#   1. Join the Apple Developer Program. Create a "Developer ID Application" certificate at
#      https://developer.apple.com/account/resources/certificates and open it to add it to your login keychain.
#   2. Save a notarization login in your keychain (it asks for an app-specific password):
#        xcrun notarytool store-credentials afm-notary --apple-id YOU --team-id TEAM
#
# AFM_SIGN_IDENTITY picks a certificate when you have several. AFM_NOTARY_PROFILE picks another saved login.
set -euo pipefail
cd "$(dirname "$0")/.."

PROFILE="${AFM_NOTARY_PROFILE:-afm-notary}"
APP="build/AFM Studio.app"
VERSION=$(sed -n 's/.*string = "\(.*\)".*/\1/p' Sources/AFMKit/Version.swift)
ZIP="AFM-Studio-$VERSION.zip"
die() { echo "✗ $1" >&2; exit 1; }

FOUND=$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"$/\1/p' | sort -u)
IDENTITY="${AFM_SIGN_IDENTITY:-$FOUND}"
[ -n "$IDENTITY" ] || die "No Developer ID Application certificate in your keychain. See the setup steps at the top of scripts/release.sh."
[ "$(printf '%s\n' "$IDENTITY" | wc -l)" -eq 1 ] || die "You have several Developer ID certificates. Set AFM_SIGN_IDENTITY to one of:
$IDENTITY"
printf '%s\n' "$FOUND" | grep -qxF "$IDENTITY" || die "\"$IDENTITY\" isn't a Developer ID Application certificate in your keychain."
xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1 \
  || die "The notarization login \"$PROFILE\" doesn't work. Check your connection, or save it again (see the top of scripts/release.sh)."
echo "✓ Ready: $IDENTITY, notarization login \"$PROFILE\""
[ "${1:-}" = "--check" ] && exit 0

[ -z "$(git status --porcelain)" ] || die "There are uncommitted changes. A release must match a commit."

# The app records where its source is so it can say how to update. A download has no source folder.
AFM_SIGN_IDENTITY="$IDENTITY" AFM_SOURCE_PATH="" AFM_SOURCE_BRANCH="" bash scripts/build-app.sh
codesign --verify --deep --strict "$APP"

UPLOAD=$(mktemp -d); trap 'rm -rf "$UPLOAD"' EXIT
echo "→ Notarizing (Apple usually takes a few minutes)"
ditto -c -k --keepParent "$APP" "$UPLOAD/$ZIP"
xcrun notarytool submit "$UPLOAD/$ZIP" --keychain-profile "$PROFILE" --wait | tee "$UPLOAD/log"
grep -q "status: Accepted" "$UPLOAD/log" || die "Apple didn't accept the app. For the reasons, run: xcrun notarytool log ID --keychain-profile $PROFILE"

# The zip is made again so it holds the app with its ticket, which lets it open offline.
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
spctl --assess --type execute --verbose "$APP"
rm -f "build/$ZIP" "build/$ZIP.sha256"
ditto -c -k --keepParent "$APP" "build/$ZIP"
(cd build && shasum -a 256 "$ZIP" > "$ZIP.sha256")

echo "✓ build/$ZIP is signed, notarized and ready to attach to the v$VERSION release"
