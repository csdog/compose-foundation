#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."

output="$(mkdir -p "${1:?pass the artifact directory}" && cd "$1" && pwd)"
layout="${2:-ltr}"
edges="${3:-trailing}"
appearance="${4:-light}"
case "$layout:$edges" in
  ltr:trailing|rtl:trailing|ltr:vertical) ;;
  *) echo "Unsupported Sheet motion layout and edges: $layout:$edges" >&2; exit 2 ;;
esac
case "$appearance:$edges" in
  light:*|dark:trailing) ;;
  *) echo "Unsupported Sheet motion appearance and edges: $appearance:$edges" >&2; exit 2 ;;
esac
scratch="$(mktemp -d)"
device=
recording=
cleanup() {
  if [[ -n "$recording" ]]; then kill -INT "$recording" 2>/dev/null || true; fi
  if [[ -n "$device" ]]; then xcrun simctl delete "$device" || true; fi
  rm -rf "$scratch"
}
trap cleanup EXIT

swiftui=shadcn/iosApp
app="$scratch/ComposeFoundationAudit.app"
bundle=com.toutiaoyan.compose.foundation.audit
mkdir "$app"
cp "$swiftui/validation/IOSAuditInfo.plist" "$app/Info.plist"
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
xcrun --sdk iphonesimulator swiftc -sdk "$sdk" -parse-as-library -swift-version 6 \
  -target "$(uname -m)-apple-ios14.0-simulator" \
  "$swiftui"/Sources/ComposeFoundationSwiftUI/*.swift \
  "$swiftui/validation/IOSNovaSideSheetMotionAudit.swift" -o "$app/ComposeFoundationAudit"

device="$(xcrun simctl create 'Nova Side Sheet Motion Diagnostic' com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro \
  com.apple.CoreSimulator.SimRuntime.iOS-26-2)"
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
xcrun simctl ui "$device" appearance "$appearance"
xcrun simctl status_bar "$device" override --time '9:41' --dataNetwork wifi \
  --wifiMode active --wifiBars 3 --cellularMode active --cellularBars 4 \
  --batteryState discharging --batteryLevel 100
xcrun simctl install "$device" "$app"
documents="$(xcrun simctl get_app_container "$device" "$bundle" data)/Documents"
mkdir -p "$documents"
open_command="$documents/open-sheet"
close_command="$documents/close-sheet"
layer_trace="$documents/nova-side-sheet-layer-trace.json"
vertical_ready="$documents/vertical-sheet-open"
{
  git rev-parse HEAD
  printf 'Layout: %s, edges: %s, appearance: %s\n' "$layout" "$edges" "$appearance"
  xcodebuild -version
  xcrun simctl list devices booted
  ffmpeg -version | sed -n '1p'
} >"$output/environment.txt"

wait_for_marker() {
  local channel="$1" screenshot="$2" attempt
  for attempt in {1..20}; do
    if xcrun simctl io "$device" screenshot "$screenshot" >/dev/null 2>&1 &&
      python3 - "$screenshot" "$channel" <<'PYTHON'
from PIL import Image
import sys

with Image.open(sys.argv[1]) as image:
    colors = image.convert("RGB").getpixel((24, 216))
channel = int(sys.argv[2])
sys.exit(0 if colors[channel] > 180 and max(c for i, c in enumerate(colors) if i != channel) < 80 else 1)
PYTHON
    then return 0
    fi
    sleep 1
  done
  echo "The simulator did not render the expected Sheet marker channel $channel" >&2
  return 1
}

launch_closed() {
  local screenshot="$1" edge="$2"
  rm -f "$open_command" "$close_command" "$layer_trace" "$vertical_ready"
  set --
  if [[ "$appearance" == dark ]]; then set -- "$@" --sheet-motion-dark; fi
  if [[ "$layout" == rtl ]]; then set -- "$@" --sheet-motion-rtl; fi
  if [[ "$edge" != trailing ]]; then set -- "$@" "--sheet-motion-$edge"; fi
  xcrun simctl launch --terminate-running-process "$device" "$bundle" "$@"
  wait_for_marker 0 "$screenshot"
}

record_cycle() {
  local destination="$1" edge="$2" attempt
  mkdir -p "$destination"
  launch_closed "$destination/before.png" "$edge"
  xcrun simctl io "$device" recordVideo --codec=h264 "$destination/recording.mov" >"$destination/recording.log" 2>&1 &
  recording=$!
  for attempt in {1..30}; do
    if grep -q 'Recording started' "$destination/recording.log"; then break; fi
    kill -0 "$recording"
    sleep 1
  done
  grep -q 'Recording started' "$destination/recording.log"
  sleep 1
  touch "$open_command"
  sleep 1
  if [[ "$edge" != trailing ]]; then
    for attempt in {1..12}; do
      if [[ -f "$vertical_ready" ]]; then break; fi
      sleep 1
    done
  fi
  wait_for_marker 1 "$destination/opened.png"
  touch "$close_command"
  if [[ "$edge" == trailing ]]; then
    sleep 2
  else
    for attempt in {1..12}; do
      if [[ -f "$layer_trace" ]]; then break; fi
      sleep 1
    done
  fi
  kill -INT "$recording"
  wait "$recording" || test "$?" -eq 130
  recording=
  wait_for_marker 2 "$destination/closed.png"
  if [[ -f "$layer_trace" ]]; then cp "$layer_trace" "$destination/layer-trace.json"; fi
}

# Warm the app and simulator before recording on the same device.
launch_closed "$scratch/warm-up-closed.png" trailing
touch "$open_command"
wait_for_marker 1 "$scratch/warm-up-open.png"
sleep 1
touch "$close_command"
wait_for_marker 2 "$scratch/warm-up-after.png"

if [[ "$edges" == vertical ]]; then
  record_cycle "$output/top" top
  record_cycle "$output/bottom" bottom
  python3 "$swiftui/validation/report_nova_side_sheet_motion.py" "$output" --vertical
else
  record_cycle "$output" trailing
  python3 "$swiftui/validation/report_nova_side_sheet_motion.py" "$output" --layout "$layout" --appearance "$appearance"
fi
