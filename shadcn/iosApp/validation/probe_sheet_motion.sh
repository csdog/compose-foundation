#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."

output="$(mkdir -p "${1:?pass the artifact directory}" && cd "$1" && pwd)"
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
  "$swiftui/validation/IOSSheetMotionAudit.swift" -o "$app/ComposeFoundationAudit"

device="$(xcrun simctl create 'Sheet Motion Diagnostic' com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro \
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
trigger="$documents/open-sheet"
layer_trace="$documents/sheet-layer-trace.json"
{
  git rev-parse HEAD
  xcodebuild -version
  xcrun simctl list devices booted
  ffmpeg -version | sed -n '1p'
} >"$output/environment.txt"

wait_for_marker() {
  local color="$1" screenshot="$2" attempt
  for attempt in {1..30}; do
    if xcrun simctl io "$device" screenshot "$screenshot" >/dev/null 2>&1 &&
      python3 - "$screenshot" "$color" <<'PY'
from PIL import Image
import sys

with Image.open(sys.argv[1]) as img:
    red, green, blue = img.convert("RGB").getpixel((24, 216))
selected = red > 180 and max(green, blue) < 80 if sys.argv[2] == "red" else green > 180 and max(red, blue) < 80
sys.exit(0 if selected else 1)
PY
    then return 0
    fi
    sleep 1
  done
  echo "The simulator did not render the $color trigger marker" >&2
  return 1
}

launch_closed() {
  rm -f "$trigger" "$layer_trace"
  xcrun simctl launch --terminate-running-process "$device" "$bundle"
  wait_for_marker red "$1"
}

# Warm up the same installed app and Sheet once before the two recorded launches.
launch_closed "$scratch/warm-up-before.png"
touch "$trigger"
wait_for_marker green "$scratch/warm-up-after.png"
sleep 2

for take in 1 2; do
  run="$output/run-$take"
  mkdir "$run"
  launch_closed "$run/before.png"
  xcrun simctl io "$device" recordVideo --codec=h264 "$run/recording.mov" >"$run/recording.log" 2>&1 &
  recording=$!
  for attempt in {1..30}; do
    if grep -q 'Recording started' "$run/recording.log"; then break; fi
    kill -0 "$recording"
    sleep 1
  done
  grep -q 'Recording started' "$run/recording.log"
  sleep 1
  touch "$trigger"
  sleep 3
  kill -INT "$recording"
  wait "$recording" || test "$?" -eq 130
  recording=
  wait_for_marker green "$run/after.png"
  if [[ -f "$layer_trace" ]]; then cp "$layer_trace" "$run/layer-trace.json"; fi
  python3 "$swiftui/validation/report_sheet_motion.py" "$run/recording.mov" --layer-trace "$run/layer-trace.json"
done
