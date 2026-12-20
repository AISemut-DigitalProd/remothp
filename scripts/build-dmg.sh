#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="RemotHP"
APP_BUNDLE="$ROOT_DIR/build/${APP_NAME}.app"
BG_IMAGE="$ROOT_DIR/assets/dmg-background.png"
DMG_STAGING="$ROOT_DIR/build/dmg-staging"
DMG_RW="$ROOT_DIR/build/${APP_NAME}-rw.dmg"
DMG_OUT="$ROOT_DIR/build/${APP_NAME}-macOS-arm64.dmg"
MOUNT_DIR="/Volumes/${APP_NAME}"

if [ ! -d "$APP_BUNDLE" ]; then
    "$ROOT_DIR/scripts/build-app.sh"
fi

# Ad-hoc sign the app bundle so macOS accepts local execution cleanly after xattr -cr
codesign --force --deep --sign - "$APP_BUNDLE"

rm -rf "$DMG_STAGING" "$DMG_RW" "$DMG_OUT"
mkdir -p "$DMG_STAGING/.background"

cp -R "$APP_BUNDLE" "$DMG_STAGING/${APP_NAME}.app"
ln -s /Applications "$DMG_STAGING/Applications"
cp "$BG_IMAGE" "$DMG_STAGING/.background/dmg-background.png"

cat > "$DMG_STAGING/install.sh" <<'EOF'
#!/bin/sh
set -eu

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_SRC="$SCRIPT_DIR/RemotHP.app"
APP_DST="/Applications/RemotHP.app"

if [ ! -d "$APP_SRC" ]; then
    echo "Error: RemotHP.app not found next to install.sh."
    exit 1
fi

echo "==> Closing any running RemotHP instance..."
pkill -x RemotHP 2>/dev/null || true

echo "==> Copying RemotHP.app to /Applications..."
rm -rf "$APP_DST"
cp -R "$APP_SRC" "$APP_DST"

echo "==> Clearing macOS Gatekeeper quarantine flag..."
xattr -cr "$APP_DST"

echo "==> Refreshing local ad-hoc signature..."
codesign --force --deep --sign - "$APP_DST" >/dev/null 2>&1 || true

echo "==> Launching RemotHP..."
open "$APP_DST"

echo "Done! RemotHP is installed in /Applications."
EOF
chmod +x "$DMG_STAGING/install.sh"

cat > "$DMG_STAGING/HOW_TO_INSTALL.txt" <<'EOF'
RemotHP for macOS (No Apple Developer ID / Unsigned Build)
=========================================================

Easy Install (Recommended):
1. Open Terminal (press Cmd + Space, type "Terminal", press Enter).
2. Type:  sh  (with a trailing space)
3. Drag "install.sh" from this window into Terminal and press Enter.

This will copy RemotHP.app to /Applications, clear the macOS quarantine
flag (xattr -cr), and launch RemotHP automatically.

Manual Install:
1. Drag RemotHP.app into Applications.
2. Open Terminal and run:
   xattr -cr /Applications/RemotHP.app && open /Applications/RemotHP.app
EOF

# Detach stale mount if present
if [ -d "$MOUNT_DIR" ]; then
    hdiutil detach "$MOUNT_DIR" -force >/dev/null 2>&1 || true
fi

echo "==> Creating writable staging DMG..."
hdiutil create \
    -volname "$APP_NAME" \
    -srcfolder "$DMG_STAGING" \
    -ov \
    -format UDRW \
    "$DMG_RW"

echo "==> Mounting staging DMG to configure Finder background & icon layout..."
hdiutil attach -readwrite -noverify -noautoopen "$DMG_RW" -mountpoint "$MOUNT_DIR" >/dev/null
chflags hidden "$MOUNT_DIR/.background" || true

# Apply Finder window appearance, background image, and exact icon positions
osascript <<EOF
tell application "Finder"
    tell disk "${APP_NAME}"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set bounds of container window to {200, 140, 860, 568}
        set viewOptions to the icon view options of container window
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 84
        set text size of viewOptions to 12
        set background picture of viewOptions to file ".background:dmg-background.png"
        set position of item "${APP_NAME}.app" of container window to {165, 162}
        set position of item "Applications" of container window to {495, 162}
        set position of item "install.sh" of container window to {104, 314}
        set position of item "HOW_TO_INSTALL.txt" of container window to {554, 322}
        close
        open
        update without registering applications
        delay 1
        close
    end tell
end tell
EOF

sync
hdiutil detach "$MOUNT_DIR" >/dev/null

echo "==> Compressing final read-only DMG..."
hdiutil convert "$DMG_RW" -format UDZO -imagekey zlib-level=9 -ov -o "$DMG_OUT" >/dev/null
rm -rf "$DMG_STAGING" "$DMG_RW"

ls -lh "$DMG_OUT"
