#!/bin/bash
# One-shot install: builds AIMonitor, installs it to /Applications, and
# registers it with launchd so it starts automatically at every login and
# restarts itself if it ever crashes. Run this once; nothing further is
# needed after it finishes.
#
#   cd AIMonitor_corrected
#   chmod +x install.sh
#   ./install.sh
#
# Re-running this later (e.g. after pulling in code changes) is safe — it
# stops the running instance, rebuilds, reinstalls, and restarts it.
set -e

APP_NAME="AIMonitor"
BUNDLE_ID="com.ved.aimonitor"
APP_DIR="${APP_NAME}.app"
INSTALL_DIR="/Applications"
INSTALLED_APP="${INSTALL_DIR}/${APP_DIR}"
PLIST_SRC="com.ved.aimonitor.plist"
PLIST_DEST="$HOME/Library/LaunchAgents/${BUNDLE_ID}.plist"

echo "==> Stopping any previously running AIMonitor (safe if this is a first install)..."
launchctl unload "$PLIST_DEST" 2>/dev/null || true
pkill -x "$APP_NAME" 2>/dev/null || true
sleep 1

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

echo "==> Ad-hoc signing (removes the 'unidentified developer' prompt on this Mac"
echo "    specifically — not a notarized signature, won't transfer to another Mac)..."
codesign --force --deep --sign - "$APP_DIR"

echo "==> Installing to ${INSTALL_DIR}..."
rm -rf "$INSTALLED_APP"
if ! cp -R "$APP_DIR" "$INSTALL_DIR/" 2>/dev/null; then
    echo "    No write permission on ${INSTALL_DIR} without elevation — asking for your password:"
    sudo cp -R "$APP_DIR" "$INSTALL_DIR/"
    sudo chown -R "$(whoami)" "$INSTALLED_APP"
fi

echo "==> Registering with launchd (starts at login, restarts on crash, capped to"
echo "    one restart per 10s so a crash-loop can't spin the CPU or battery)..."
mkdir -p "$HOME/Library/LaunchAgents"
cp "$PLIST_SRC" "$PLIST_DEST"
launchctl load -w "$PLIST_DEST"

echo ""
echo "==> Done. AIMonitor is installed, running, and will start automatically"
echo "    every time you log in — check your menu bar now."
echo "    Logs (if anything looks wrong): /tmp/aimonitor.log and /tmp/aimonitor.err"
echo "    GPU monitoring needs one extra manual step — see README.md."
echo "    To remove everything: ./uninstall.sh"
