#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."

output="$(mkdir -p "${1:?pass the artifact directory}" && cd "$1" && pwd)"
scratch="$(mktemp -d)"
device=
recording=
cleanup() {
  if [[ -n "$recording" ]]; then
    kill -INT "$recording" 2>/dev/null || true
    wait "$recording" 2>/dev/null || true
  fi
  if [[ -n "$device" ]]; then xcrun simctl delete "$device" || true; fi
  rm -rf "$scratch"
}
trap cleanup EXIT

swiftui=shadcn/iosApp
sources="$swiftui/Sources/ComposeFoundationSwiftUI"
app="$scratch/ComposeFoundationAudit.app"
bundle=com.toutiaoyan.compose.foundation.audit
mkdir "$app"
cp "$swiftui/validation/IOSAuditInfo.plist" "$app/Info.plist"
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
xcrun --sdk iphonesimulator swiftc -sdk "$sdk" -parse-as-library -swift-version 6 \
  -target "$(uname -m)-apple-ios14.0-simulator" \
  "$sources"/Foundation{Theme,ButtonStyle,PresentationHeader,Sheet}.swift \
  "$swiftui/validation/IOSStandardSheetOpeningAudit.swift" -o "$app/ComposeFoundationAudit"

device="$(xcrun simctl create 'Standard Sheet Opening Diagnostic' com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro \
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
{
  git rev-parse HEAD
  git hash-object "$sources/FoundationSheet.swift"
  printf '%s\n' 'Vega light, standard top and bottom opening'
  xcodebuild -version
  xcrun simctl list devices booted
  ffmpeg -version | sed -n '1p'
} > "$output/environment.txt"

wait_for_marker() {
  local channel="$1" screenshot="$2" attempt
  for attempt in {1..20}; do
    if [[ -f "$documents/reduce-motion-enabled" ]]; then
      echo "Sheet opening evidence unavailable because Reduce Motion is enabled." >&2
      return 1
    fi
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
  local destination="$1" edge="$2"
  rm -f "$documents/open-sheet" "$documents/reduce-motion-enabled"
  xcrun simctl launch --terminate-running-process "$device" "$bundle" "--sheet-motion-$edge"
  wait_for_marker 0 "$destination"
}

# Warm the existing simulator and the Sheet on the same binary before either recording.
launch_closed "$scratch/warm-before.png" top
touch "$documents/open-sheet"
wait_for_marker 1 "$scratch/warm-open.png"

for edge in top bottom; do
  destination="$output/$edge"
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
  touch "$documents/open-sheet"
  # Capture the open marker and settled frames without a competing simctl screenshot.
  # The video report checks the marker and original frame cadence.
  sleep 1
  kill -INT "$recording"
  wait "$recording" || test "$?" -eq 130
  recording=
  wait_for_marker 1 "$destination/opened.png"
done

python3 "$swiftui/validation/report_standard_sheet_opening.py" "$output"
