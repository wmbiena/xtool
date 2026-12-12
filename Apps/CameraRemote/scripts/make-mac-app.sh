#!/bin/bash
# Builds "Camera Remote.app" for macOS from the CameraRemoteMac product.
# Usage: scripts/make-mac-app.sh [debug|release]
set -euo pipefail

config="${1:-release}"
cd "$(dirname "$0")/.."

swift build -c "$config" --product CameraRemoteMac
bin_dir="$(swift build -c "$config" --show-bin-path)"

app="build/Camera Remote.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$bin_dir/CameraRemoteMac" "$app/Contents/MacOS/CameraRemote"

# Start from the iOS Info.plist (usage descriptions) and add the Mac keys.
cp Resources/Info.plist "$app/Contents/Info.plist"
plist="$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Add :CFBundleIdentifier string se.wmbiena.CameraRemote.mac" "$plist"
/usr/libexec/PlistBuddy -c "Add :CFBundleName string Camera Remote" "$plist"
/usr/libexec/PlistBuddy -c "Add :CFBundleExecutable string CameraRemote" "$plist"
/usr/libexec/PlistBuddy -c "Add :CFBundlePackageType string APPL" "$plist"
/usr/libexec/PlistBuddy -c "Add :CFBundleShortVersionString string 1.0" "$plist"
/usr/libexec/PlistBuddy -c "Add :CFBundleVersion string 1" "$plist"
/usr/libexec/PlistBuddy -c "Add :LSMinimumSystemVersion string 14.0" "$plist"
/usr/libexec/PlistBuddy -c "Add :NSPrincipalClass string NSApplication" "$plist"

codesign --force --sign - "$app"
echo "Built $app"
echo "Run it with: open \"$app\""
