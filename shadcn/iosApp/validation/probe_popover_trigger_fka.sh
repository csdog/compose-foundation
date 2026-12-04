#!/usr/bin/env bash
set -euo pipefail

output="${1:?Pass an output directory for the PopoverTrigger audit}"
mkdir -p "$output"
output="$(cd "$output" && pwd)"
validation="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
bundle=com.toutiaoyan.compose.foundation.audit
work="$(mktemp -d)"
device=''
cleanup() {
    if [[ -n "$device" ]]; then xcrun simctl delete "$device" || true; fi
    rm -rf "$work"
}
trap cleanup EXIT

app="$work/ComposeFoundationAudit.app"
mkdir -p "$app"
cp "$validation/IOSAuditInfo.plist" "$app/Info.plist"
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
xcrun --sdk iphonesimulator swiftc -sdk "$sdk" -parse-as-library -swift-version 6 \
    -target "$(uname -m)-apple-ios14.0-simulator" \
    "$validation"/../Sources/ComposeFoundationSwiftUI/*.swift \
    "$validation"/{AuditFixtures,IOSAuditApp}.swift -o "$app/ComposeFoundationAudit"

device="$(xcrun simctl create 'PopoverTrigger hardware keyboard audit' \
    com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro com.apple.CoreSimulator.SimRuntime.iOS-26-2)"
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" "$app"
POPOVER_FKA_OUTPUT="$output" SIMULATOR_HID_PILLOW=1 bash "$validation/with_simulator_hid.sh" \
    "$device" "$output" "$validation/probe_popover_trigger_fka.py" "$bundle"
