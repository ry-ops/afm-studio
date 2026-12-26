#!/usr/bin/env bash
# Builds the sandboxed Mac App Store edition into ./build/appstore. The full version comes from build-app.sh.
#   bash scripts/build-appstore.sh             signed for testing on this Mac
#   bash scripts/build-appstore.sh --package   also make the signed installer package for the App Store
#   bash scripts/build-appstore.sh --validate  also have Apple check it. Nothing is submitted.
#
# --package and --validate need Xcode, signed in to the developer account (Xcode > Settings > Apple Accounts).
# Xcode creates the certificates and the store profile it needs. AFM_TEAM_ID picks a team when you have several.
set -euo pipefail
case "${1:-}" in ""|--package|--validate) ;; *) echo "Unknown option $1" >&2; exit 2 ;; esac
cd "$(dirname "$0")/.."

APP="build/appstore/AFM Studio.app"
VERSION=$(sed -n 's/.*string = "\(.*\)".*/\1/p' Sources/AFMKit/Version.swift)
# Every upload to App Store Connect needs a higher build number.
BUILD=${AFM_BUILD_NUMBER:-$(git rev-list --count HEAD)}

# Its own build folder, so the two editions never share compiled files.
export AFM_APP_STORE=1
FLAGS=(-c release --product AFMStudio --scratch-path .build/appstore)
echo "→ Building the App Store edition…"
swift build "${FLAGS[@]}"
BIN=$(swift build "${FLAGS[@]}" --show-bin-path)

echo "→ Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/AFMStudio" "$APP/Contents/MacOS/AFMStudio"
if [ ! -f build/AppIcon.icns ]; then
  swift scripts/make-icon.swift build/AppIcon.iconset >/dev/null
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# The App Store wants to know which Xcode and SDK built the app. Xcode fills these in for its own projects.
xcode() { xcodebuild -version 2>/dev/null | sed -n "$1" || true; }
XCODE=$(xcode 's/^Xcode //p')
XCODE_BUILD=$(xcode 's/^Build version //p')
SDK=$(xcrun --sdk macosx --show-sdk-version)
SDK_BUILD=$(xcrun --sdk macosx --show-sdk-build-version)

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>AFM Studio</string>
  <key>CFBundleDisplayName</key><string>AFM Studio</string>
  <key>CFBundleIdentifier</key><string>dev.ry-ops.afm-studio.appstore</string>
  <key>CFBundleExecutable</key><string>AFMStudio</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${BUILD}</string>
  <key>CFBundleSupportedPlatforms</key><array><string>MacOSX</string></array>
  <key>LSMinimumSystemVersion</key><string>27.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>Copyright © 2026 ry-ops</string>
  <key>ITSAppUsesNonExemptEncryption</key><false/>
  <key>BuildMachineOSBuild</key><string>$(sw_vers -buildVersion)</string>
  <key>DTPlatformName</key><string>macosx</string>
  <key>DTPlatformVersion</key><string>${SDK}</string>
  <key>DTPlatformBuild</key><string>${SDK_BUILD}</string>
  <key>DTSDKName</key><string>macosx${SDK}</string>
  <key>DTSDKBuild</key><string>${SDK_BUILD}</string>
  <key>DTXcode</key><string>$(echo "$XCODE" | awk -F. '{ printf "%02d%d%d", $1, $2, $3 }')</string>
  <key>DTXcodeBuild</key><string>${XCODE_BUILD}</string>
</dict>
</plist>
PLIST

source scripts/signing.sh
echo "→ Signing $SIGN_NOTE"
codesign --force $SIGN_FLAGS --entitlements scripts/AppStore.entitlements --sign "$SIGN" "$APP"
codesign --verify --deep --strict "$APP"
echo "✓ Built $APP ($VERSION, build $BUILD)"
[ -n "${1:-}" ] || exit 0

# Xcode signs and packages from an archive, so put the app in one.
TEAM=${AFM_TEAM_ID:-$(security find-certificate -c "Apple Development" -p 2>/dev/null | openssl x509 -noout -subject -nameopt multiline 2>/dev/null | sed -n 's/.*organizationalUnitName *= //p')}
[ -n "$TEAM" ] || { echo "✗ No Apple Development certificate found. Set AFM_TEAM_ID to your team ID." >&2; exit 1; }
ARCHIVE="build/appstore/AFM Studio.xcarchive"
rm -rf "$ARCHIVE"
mkdir -p "$ARCHIVE/Products/Applications" "$ARCHIVE/dSYMs"
cp -R "$APP" "$ARCHIVE/Products/Applications/"
dsymutil "$BIN/AFMStudio" -o "$ARCHIVE/dSYMs/AFM Studio.app.dSYM"
cat > "$ARCHIVE/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>ArchiveVersion</key><integer>2</integer>
  <key>CreationDate</key><date>$(date -u +%Y-%m-%dT%H:%M:%SZ)</date>
  <key>Name</key><string>AFM Studio</string>
  <key>SchemeName</key><string>AFMStudio</string>
  <key>ApplicationProperties</key>
  <dict>
    <key>ApplicationPath</key><string>Applications/AFM Studio.app</string>
    <key>Architectures</key><array><string>arm64</string></array>
    <key>CFBundleIdentifier</key><string>dev.ry-ops.afm-studio.appstore</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>${BUILD}</string>
    <key>Team</key><string>${TEAM}</string>
  </dict>
</dict>
</plist>
PLIST

# export METHOD FOLDER
export_archive() {
  local options="build/appstore/$1.plist"
  rm -f "$options"
  plutil -create xml1 "$options"
  plutil -insert method -string "$1" "$options"
  plutil -insert teamID -string "$TEAM" "$options"
  plutil -insert signingStyle -string automatic "$options"
  plutil -insert manageAppVersionAndBuildNumber -bool NO "$options"
  # Xcode requires "upload" for validation, because it sends the app to Apple's checks. No build is delivered.
  [ "$1" != validation ] || plutil -insert destination -string upload "$options"
  rm -rf "$2"
  xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$2" -exportOptionsPlist "$options" -allowProvisioningUpdates
}

if [ "$1" = "--package" ]; then
  echo "→ Packaging for the App Store"
  export_archive app-store-connect build/appstore/package
  pkgutil --check-signature build/appstore/package/*.pkg
  echo "✓ Package in build/appstore/package"
else
  echo "→ Asking Apple to validate the app"
  export_archive validation build/appstore/validation
  echo "✓ Apple's validation passed. Nothing was submitted."
fi
