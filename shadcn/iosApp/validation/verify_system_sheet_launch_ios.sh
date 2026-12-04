#!/usr/bin/env bash
set -euo pipefail

device=${1:?Pass the UDID of a booted simulator}
output=${2:?Pass a fresh directory for evidence}
validation=$(cd "$(dirname "$0")" && pwd)
swiftui=$(dirname "$validation")
work=$(mktemp -d)
suffix=$(uuidgen | tr -d '-' | tr '[:upper:]' '[:lower:]')
bundle="com.toutiaoyan.compose.foundation.audit.sheetlaunch.r$suffix"
app="$work/SystemSheetLaunchAudit.app"
installed=false
cleanup() {
  if [[ "$installed" == true ]]; then xcrun simctl uninstall "$device" "$bundle" || true; fi
  rm -rf "$work"
}
trap cleanup EXIT
mkdir -p "$app" "$output"
cp "$validation/IOSAuditInfo.plist" "$app/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $bundle" "$app/Info.plist"
/usr/libexec/PlistBuddy -c \
  "Set :UIApplicationSceneManifest:UISceneConfigurations:UIWindowSceneSessionRoleApplication:0:UISceneDelegateClassName IOSSystemSheetLaunchSceneDelegate" \
  "$app/Info.plist"
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
xcrun --sdk iphonesimulator swiftc -sdk "$sdk" -g -parse-as-library -swift-version 6 \
  -target "$(uname -m)-apple-ios14.0-simulator" "$swiftui"/Sources/ComposeFoundationSwiftUI/*.swift \
  "$validation/IOSSystemSheetLaunchAudit.swift" -o "$app/ComposeFoundationAudit"
installed=true
python3 - "$device" "$app" <<'PY'
import subprocess
import sys

subprocess.run(["xcrun", "simctl", "install", *sys.argv[1:]], check=True, timeout=90)
PY
bash "$validation/with_simulator_hid.sh" "$device" "$output" "$validation/verify_overlay_focus.py" \
  "$bundle" --sheet-launch-controls --launch-diagnostics "$output/launch"
