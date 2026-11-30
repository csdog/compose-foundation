#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."

output="$(mkdir -p "${1:?pass the artifact directory}" && cd "$1" && pwd)"
work="$(mktemp -d)"
device=
cleanup() {
  if [[ -n "$device" ]]; then xcrun simctl delete "$device" || true; fi
  rm -rf "$work"
}
trap cleanup EXIT

swiftui=shadcn/iosApp
app="$work/ComposeFoundationAudit.app"
mkdir "$app"
cp "$swiftui/validation/IOSAuditInfo.plist" "$app/Info.plist"
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
xcrun --sdk iphonesimulator swiftc -sdk "$sdk" -parse-as-library -swift-version 6 \
  -target "$(uname -m)-apple-ios14.0-simulator" \
  "$swiftui"/Sources/ComposeFoundationSwiftUI/*.swift \
  "$swiftui/validation/IOSSpinnerMotionAudit.swift" -o "$app/ComposeFoundationAudit"

device="$(xcrun simctl create 'Spinner Motion Diagnostic' com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro \
  com.apple.CoreSimulator.SimRuntime.iOS-26-2)"
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" "$app"
{
  git rev-parse HEAD
  xcodebuild -version
  xcrun simctl list devices booted
} >"$output/environment.txt"
python3 "$swiftui/validation/verify_spinner_motion.py" "$device" "$output"
