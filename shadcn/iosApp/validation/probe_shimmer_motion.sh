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
bundle=com.toutiaoyan.compose.foundation.audit
mkdir "$app"
cp "$swiftui/validation/IOSAuditInfo.plist" "$app/Info.plist"
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
source="$swiftui/Sources/ComposeFoundationSwiftUI/FoundationShimmer.swift"
xcrun --sdk iphonesimulator swiftc -sdk "$sdk" -parse-as-library -swift-version 6 \
  -target "$(uname -m)-apple-ios14.0-simulator" "$source" \
  "$swiftui/validation/IOSShimmerMotionAudit.swift" -o "$app/ComposeFoundationAudit"

device="$(xcrun simctl create 'Shimmer Motion Diagnostic' com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro \
  com.apple.CoreSimulator.SimRuntime.iOS-26-2)"
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
xcrun simctl spawn "$device" defaults write com.apple.Accessibility ReduceMotionEnabled -bool NO
xcrun simctl ui "$device" appearance light
xcrun simctl install "$device" "$app"
{
  git rev-parse HEAD
  git hash-object "$source"
  xcodebuild -version
  xcrun simctl list devices booted
} >"$output/environment.txt"

export SHIMMER_MOTION_OUTPUT="$output"
bash "$swiftui/validation/with_simulator_hid.sh" "$device" "$output" \
  "$swiftui/validation/capture_shimmer_motion.py" "$bundle"
