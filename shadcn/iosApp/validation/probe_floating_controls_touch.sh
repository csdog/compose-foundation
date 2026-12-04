#!/usr/bin/env bash
set -euo pipefail

app=${2:?Pass the shared simulator audit app}
output=${3:?Pass a directory for lane evidence}
validation="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
case "${1:-}" in
  tooltip)
    model=iPhone-17-Pro
    driver=verify_tooltip_touch.py
    driver_args=("$output")
    ;;
  choice)
    model=iPad-mini-A17-Pro
    driver=capture_choice_groups_open.py
    driver_args=(--output "$output")
    ;;
  *) echo 'Select tooltip or choice.' >&2; exit 2 ;;
esac

mkdir -p "$output"
test -x "$app/ComposeFoundationAudit"
device=''
cleanup() {
  if [[ -n "$device" ]]; then
    xcrun simctl shutdown "$device" || true
    xcrun simctl delete "$device" || true
  fi
}
trap cleanup EXIT

device="$(xcrun simctl create "SwiftUI $model touch audit" \
  "com.apple.CoreSimulator.SimDeviceType.$model" com.apple.CoreSimulator.SimRuntime.iOS-26-2)"
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
xcrun simctl ui "$device" appearance light
xcrun simctl install "$device" "$app"
bash "$validation/with_simulator_hid.sh" "$device" "$output" "$validation/$driver" \
  com.toutiaoyan.compose.foundation.audit "${driver_args[@]}"
