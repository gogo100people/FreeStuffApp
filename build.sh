#!/bin/bash
# Builds FreeStuffApp.swift into build/FreeStuff.app and build/FreeStuff.ipa (unsigned).
# Needs the iOS SDK, i.e. Xcode installed on the machine running this. No project needed.
set -euo pipefail
cd "$(dirname "$0")"

NAME=FreeStuff
BUNDLE_ID="${BUNDLE_ID:-com.example.freestuff}"
APP="build/Payload/$NAME.app"

rm -rf build
mkdir -p "$APP"

xcrun --sdk iphoneos swiftc \
  -parse-as-library -O -swift-version 5 \
  -target arm64-apple-ios17.0 \
  -module-name "$NAME" \
  FreeStuffApp.swift -o "$APP/$NAME"

cat > "$APP/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleExecutable</key><string>$NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleDisplayName</key><string>Free Stuff</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleSupportedPlatforms</key><array><string>iPhoneOS</string></array>
  <key>MinimumOSVersion</key><string>17.0</string>
  <key>LSRequiresIPhoneOS</key><true/>
  <key>UIDeviceFamily</key><array><integer>2</integer></array>
  <key>UIRequiredDeviceCapabilities</key><array><string>arm64</string></array>
  <key>UILaunchScreen</key><dict/>
  <key>UIApplicationSceneManifest</key>
  <dict><key>UIApplicationSupportsMultipleScenes</key><true/></dict>
  <key>UISupportedInterfaceOrientations</key>
  <array>
    <string>UIInterfaceOrientationPortrait</string>
    <string>UIInterfaceOrientationPortraitUpsideDown</string>
    <string>UIInterfaceOrientationLandscapeLeft</string>
    <string>UIInterfaceOrientationLandscapeRight</string>
  </array>
</dict>
</plist>
EOF

(cd build && zip -qry "$NAME.ipa" Payload)
mv "$APP" "build/$NAME.app"
rmdir build/Payload
# Zipped copy: GitHub artifacts drop the executable bit from a bare .app
(cd build && zip -qry "$NAME.app.zip" "$NAME.app")
echo "Built build/$NAME.app, build/$NAME.app.zip and build/$NAME.ipa (unsigned)"