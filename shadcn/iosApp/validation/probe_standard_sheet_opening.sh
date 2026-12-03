#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."

output="$(mkdir -p "${1:?pass the artifact directory}" && cd "$1" && pwd)"
edges="${2:-both}"
case "$edges" in
  both|top) ;;
  *) echo "Unsupported standard Sheet opening scope: $edges" >&2; exit 2 ;;
esac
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
  printf 'Vega light, standard Sheet opening scope: %s\n' "$edges"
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

start_recording() {
  local destination="$1" attempt
  xcrun simctl io "$device" recordVideo --codec=h264 "$destination/recording.mov" >"$destination/recording.log" 2>&1 &
  recording=$!
  for attempt in {1..30}; do
    if grep -q 'Recording started' "$destination/recording.log"; then break; fi
    kill -0 "$recording"
    sleep 1
  done
  grep -q 'Recording started' "$destination/recording.log"
}

stop_recording() {
  kill -INT "$recording"
  wait "$recording" || test "$?" -eq 130
  recording=
}

record_opening() {
  local destination="$1" edge="$2"
  mkdir -p "$destination"
  launch_closed "$destination/before.png" "$edge"
  start_recording "$destination"
  sleep 1
  touch "$documents/open-sheet"
  # Capture the marker and settled frames without a competing still screenshot.
  sleep 1
  stop_recording
  wait_for_marker 1 "$destination/opened.png"
}

# Warm the simulator and Sheet on the same binary before measuring either edge.
launch_closed "$scratch/warm-before.png" top
if [[ "$edges" == top ]]; then
  start_recording "$scratch"
  sleep 1
fi
touch "$documents/open-sheet"
if [[ "$edges" == top ]]; then
  sleep 1
  stop_recording
fi
wait_for_marker 1 "$scratch/warm-open.png"

report="$swiftui/validation/report_standard_sheet_opening.py"
if [[ "$edges" == both ]]; then
  record_opening "$output/top" top
  record_opening "$output/bottom" bottom
  python3 "$report" "$output"
  exit
fi

for attempt in 1 2 3; do
  destination="$output/top-attempt-$attempt"
  record_opening "$destination/top" top
  status=0
  python3 "$report" "$destination" --edge top || status=$?
  cp "$destination/standard-sheet-opening.json" "$output/standard-sheet-opening.json"
  if [[ "$status" -ne 75 || "$attempt" -eq 3 ]]; then
    exit "$status"
  fi
  printf 'Retrying top capture after incomplete source timing (%s/3)\n' "$attempt"
done
