#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."

output="${1:?Pass a directory for the Toggle Group audit}"
work="$(mktemp -d)"
device=''
cleanup() {
    if [[ -n "$device" ]]; then xcrun simctl delete "$device" || true; fi
    rm -rf "$work"
}
trap cleanup EXIT

swiftui=shadcn/iosApp
app="$work/ComposeFoundationAudit.app"
bundle=com.toutiaoyan.compose.foundation.audit
mkdir -p "$app"
cp "$swiftui/validation/IOSAuditInfo.plist" "$app/Info.plist"

device="$(xcrun simctl create 'Toggle Group USB HID audit' com.apple.CoreSimulator.SimDeviceType.iPad-mini-A17-Pro com.apple.CoreSimulator.SimRuntime.iOS-26-2)"
xcrun simctl boot "$device"
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
xcrun --sdk iphonesimulator swiftc -sdk "$sdk" -parse-as-library -swift-version 6 \
    -target "$(uname -m)-apple-ios14.0-simulator" \
    "$swiftui"/Sources/ComposeFoundationSwiftUI/Foundation{Theme,Toggle,ToggleGroup,TabsNavigation}.swift \
    "$swiftui"/validation/ToggleGroupHIDAudit.swift -o "$app/ComposeFoundationAudit"
xcrun simctl bootstatus "$device" -b
open -a Simulator --args -CurrentDeviceUDID "$device"
xcrun simctl install "$device" "$app"

TOGGLE_HID_OUTPUT="$output" bash "$swiftui/validation/with_simulator_hid.sh" "$device" "$output" \
    "$swiftui/validation/probe_toggle_group_hid.py" "$bundle"
