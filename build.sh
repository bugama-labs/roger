#!/bin/bash
# Build Roger.app and optionally install it to /Applications.
#   ./build.sh            -> builds ./build/Roger.app
#   ./build.sh install    -> also copies it to /Applications
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release --disable-keychain
APP=build/Roger.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/Roger "$APP/Contents/MacOS/Roger"
mkdir -p "$APP/Contents/Resources"
cp Resources/* "$APP/Contents/Resources/"
mkdir -p "$APP/Contents/Frameworks"
cp -R .build/artifacts/lottie-spm/Lottie/Lottie.xcframework/macos-arm64_x86_64/Lottie.framework "$APP/Contents/Frameworks/"
install_name_tool -add_rpath @executable_path/../Frameworks "$APP/Contents/MacOS/Roger"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Roger</string>
  <key>CFBundleDisplayName</key><string>Roger</string>
  <key>CFBundleIdentifier</key><string>com.yevgeniy.roger</string>
  <key>CFBundleExecutable</key><string>Roger</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>LSUIElement</key><true/>
  <key>NSServices</key>
  <array>
    <dict>
      <key>NSMenuItem</key><dict><key>default</key><string>Fix with Roger</string></dict>
      <key>NSMessage</key><string>fixText</string>
      <key>NSPortName</key><string>Roger</string>
      <key>NSSendTypes</key><array><string>NSStringPboardType</string></array>
      <key>NSReturnTypes</key><array><string>NSStringPboardType</string></array>
      <key>NSRequiredContext</key><dict/>
      <key>NSTimeout</key><string>60000</string>
    </dict>
    <dict>
      <key>NSMenuItem</key><dict><key>default</key><string>Translate with Roger</string></dict>
      <key>NSMessage</key><string>translateText</string>
      <key>NSPortName</key><string>Roger</string>
      <key>NSSendTypes</key><array><string>NSStringPboardType</string></array>
      <key>NSReturnTypes</key><array><string>NSStringPboardType</string></array>
      <key>NSRequiredContext</key><dict/>
      <key>NSTimeout</key><string>60000</string>
    </dict>
  </array>
</dict>
</plist>
PLIST

# Sign with the stable local identity when it exists, so macOS keeps Roger's Accessibility
# permission across rebuilds (an ad-hoc signature changes with every build).
SIGN_ID="Roger Local Signing"
if security find-certificate -c "$SIGN_ID" >/dev/null 2>&1; then
  codesign --force --deep --sign "$SIGN_ID" "$APP"
else
  codesign --force --deep --sign - "$APP"
fi
echo "Built $APP"

if [[ "${1:-}" == "install" ]]; then
  rm -rf /Applications/Roger.app
  cp -R "$APP" /Applications/
  echo "Installed /Applications/Roger.app"
fi
