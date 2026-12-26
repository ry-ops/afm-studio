#!/usr/bin/env bash
# Builds the sandboxed Mac App Store edition into ./build/appstore, signed for testing on this Mac.
# It doesn't install, package or upload anything. The full version comes from build-app.sh.
set -euo pipefail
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
</dict>
</plist>
PLIST

source scripts/signing.sh
echo "→ Signing $SIGN_NOTE"
codesign --force $SIGN_FLAGS --entitlements scripts/AppStore.entitlements --sign "$SIGN" "$APP"
codesign --verify --deep --strict "$APP"
echo "✓ Built $APP ($VERSION, build $BUILD)"
