#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."

output="$(mkdir -p "${1:?pass the artifact directory}" && cd "$1" && pwd)"
layout="${2:-ltr}"
mode="${3:-cycle}"
case "$mode:$layout" in
  cycle:ltr|cycle:rtl|reversal:ltr) ;;
  *) echo "Unsupported Sheet motion mode and layout: $mode:$layout" >&2; exit 2 ;;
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
xcrun simctl ui "$device" appearance light
xcrun simctl status_bar "$device" override --time '9:41' --dataNetwork wifi \
  --wifiMode active --wifiBars 3 --cellularMode active --cellularBars 4 \
  --batteryState discharging --batteryLevel 100
xcrun simctl install "$device" "$app"
documents="$(xcrun simctl get_app_container "$device" "$bundle" data)/Documents"
mkdir -p "$documents"
open_command="$documents/open-sheet"
close_command="$documents/close-sheet"
final_close_command="$documents/finish-sheet"
reopened_signal="$documents/reopened-sheet"
layer_trace="$documents/nova-side-sheet-layer-trace.json"
{
  git rev-parse HEAD
  printf 'Layout: %s, mode: %s\n' "$layout" "$mode"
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
  local screenshot="$1" recorded_mode="${2:-cycle}"
  rm -f "$open_command" "$close_command" "$final_close_command" "$reopened_signal" "$layer_trace"
  set --
  if [[ "$layout" == rtl ]]; then set -- "$@" --sheet-motion-rtl; fi
  if [[ "$recorded_mode" == reversal ]]; then set -- "$@" --sheet-motion-reversal; fi
  xcrun simctl launch --terminate-running-process "$device" "$bundle" "$@"
  wait_for_marker 0 "$screenshot"
}

# Warm the Sheet and simulator before recording a complete open/close cycle.
launch_closed "$scratch/warm-up-closed.png"
touch "$open_command"
wait_for_marker 1 "$scratch/warm-up-open.png"
sleep 1
touch "$close_command"
wait_for_marker 2 "$scratch/warm-up-after.png"

launch_closed "$output/before.png" "$mode"
xcrun simctl io "$device" recordVideo --codec=h264 "$output/recording.mov" >"$output/recording.log" 2>&1 &
recording=$!
for attempt in {1..30}; do
  if grep -q 'Recording started' "$output/recording.log"; then break; fi
  kill -0 "$recording"
  sleep 1
done
grep -q 'Recording started' "$output/recording.log"
sleep 1
touch "$open_command"
sleep 1
wait_for_marker 1 "$output/opened.png"
touch "$close_command"
if [[ "$mode" == reversal ]]; then
  for attempt in {1..20}; do
    if [[ -f "$reopened_signal" || -f "$layer_trace" ]]; then break; fi
    sleep 1
  done
  if [[ -f "$reopened_signal" ]]; then
    xcrun simctl io "$device" screenshot "$output/reopened.png"
    touch "$final_close_command"
    for attempt in {1..12}; do
      if [[ -f "$layer_trace" ]]; then break; fi
      sleep 1
    done
  fi
else
  sleep 2
fi
kill -INT "$recording"
wait "$recording" || test "$?" -eq 130
recording=
if [[ -f "$layer_trace" ]]; then cp "$layer_trace" "$output/layer-trace.json"; fi
if [[ "$mode" == reversal ]]; then
  xcrun simctl io "$device" screenshot "$output/closed.png"
  python3 "$swiftui/validation/report_nova_side_sheet_motion.py" "$output" --reversal
else
  wait_for_marker 2 "$output/closed.png"
  python3 "$swiftui/validation/report_nova_side_sheet_motion.py" "$output" --layout "$layout"
fi
