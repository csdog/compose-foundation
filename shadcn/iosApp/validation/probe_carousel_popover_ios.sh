#!/usr/bin/env bash
set -euo pipefail

output="${1:?Pass an artifact directory}"
validation="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
bundle=com.toutiaoyan.compose.foundation.audit
work="$(mktemp -d)"
device=''
cleanup() {
    if [[ -n "$device" ]]; then xcrun simctl delete "$device" || true; fi
    rm -rf "$work"
}
trap cleanup EXIT

mkdir -p "$output"
app="$work/ComposeFoundationAudit.app"
bash "$validation/build_ios_audit_app.sh" "$app"
device="$(xcrun simctl create 'SwiftUI Carousel and PopoverTrigger audit' \
    com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro com.apple.CoreSimulator.SimRuntime.iOS-26-2)"
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" "$app"
bash "$validation/with_simulator_hid.sh" "$device" "$output" \
    "$validation/probe_carousel_popover_hid.py" "$bundle" --output "$output"
