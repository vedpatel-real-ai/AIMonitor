#!/bin/bash
# Builds AIMonitor and packages it as a double-clickable AIMonitor.app
# Usage: ./build_app.sh   (run from the AIMonitor_corrected folder)
set -e

APP_NAME="AIMonitor"
BUNDLE_ID="com.ved.aimonitor"
APP_DIR="${APP_NAME}.app"

echo "==> Building release binary..."
swift build -c release

echo "==> Assembling ${APP_DIR}..."
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS"
mkdir -p "$APP_DIR/Contents/Resources"

cp ".build/release/${APP_NAME}" "$APP_DIR/Contents/MacOS/${APP_NAME}"

HAS_ICON=false
if [ -f "AppIcon.icns" ]; then
    cp "AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
    HAS_ICON=true
fi

cat > "$APP_DIR/Contents/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
$( [ "$HAS_ICON" = true ] && echo "    <key>CFBundleIconFile</key>
    <string>AppIcon</string>" )
</dict>
</plist>
EOF

echo "==> Ad-hoc signing (removes the 'unidentified developer' prompt on this Mac;"
echo "    this is NOT the same as a notarized Developer ID signature — it won't"
echo "    help on a different Mac, just this one)..."
codesign --force --deep --sign - "$APP_DIR"

echo "==> Done. ${APP_DIR} is ready."
echo "    Drag it into /Applications, then double-click to launch."
