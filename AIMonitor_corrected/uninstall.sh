#!/bin/bash
# Removes AIMonitor completely: stops it, un-registers it from launchd, and
# deletes the installed app from /Applications.
#
#   ./uninstall.sh
set -e

APP_NAME="AIMonitor"
BUNDLE_ID="com.ved.aimonitor"
INSTALLED_APP="/Applications/${APP_NAME}.app"
PLIST_DEST="$HOME/Library/LaunchAgents/${BUNDLE_ID}.plist"

echo "==> Stopping AIMonitor..."
launchctl unload "$PLIST_DEST" 2>/dev/null || true
pkill -x "$APP_NAME" 2>/dev/null || true

echo "==> Removing LaunchAgent..."
rm -f "$PLIST_DEST"

echo "==> Removing installed app..."
if ! rm -rf "$INSTALLED_APP" 2>/dev/null; then
    sudo rm -rf "$INSTALLED_APP"
fi

echo "==> Done. AIMonitor has been fully removed."
echo "    (Log files at /tmp/aimonitor.log and /tmp/aimonitor.err were left in place — delete manually if you want.)"
