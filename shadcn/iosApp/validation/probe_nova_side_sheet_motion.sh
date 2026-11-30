#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."

output="$(mkdir -p "${1:?pass the artifact directory}" && cd "$1" && pwd)"
layout="${2:-ltr}"
motion="${3:-system}"
case "$layout" in
  ltr|rtl) ;;
  *) echo "Expected ltr or rtl layout, got: $layout" >&2; exit 2 ;;
esac
case "$motion" in
  system|reduced) ;;
  *) echo "Expected system or reduced motion, got: $motion" >&2; exit 2 ;;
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
layer_trace="$documents/nova-side-sheet-layer-trace.json"
settings="$documents/nova-side-sheet-settings.json"
{
  git rev-parse HEAD
  printf 'Layout: %s\nMotion: %s\n' "$layout" "$motion"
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
  rm -f "$open_command" "$close_command" "$layer_trace" "$settings"
  if [[ "$layout" == rtl ]]; then
    xcrun simctl launch --terminate-running-process "$device" "$bundle" --sheet-motion-rtl
  else
    xcrun simctl launch --terminate-running-process "$device" "$bundle"
  fi
  wait_for_marker 0 "$1"
}

reduced_motion_observed() {
  [[ -f "$settings" ]] || return 1
  cp "$settings" "$1"
  python3 - "$1" "$layout" <<'PYTHON'
import json
from pathlib import Path
import sys

snapshot = json.loads(Path(sys.argv[1]).read_text())
print(f"Native Sheet settings: {snapshot}", flush=True)
sys.exit(0 if snapshot["layout"] == sys.argv[2]
         and snapshot["uiKitReduceMotion"] is True and snapshot["swiftUIReduceMotion"] is True else 1)
PYTHON
}

# Warm the Sheet and simulator before recording a complete open/close cycle.
if [[ "$motion" == reduced ]]; then
  xcrun simctl spawn "$device" defaults write com.apple.Accessibility ReduceMotionEnabled -bool YES
fi
launch_closed "$scratch/warm-up-closed.png"
if [[ "$motion" == reduced ]] && ! reduced_motion_observed "$output/warm-up-settings-1.json"; then
  xcrun simctl shutdown "$device"
  xcrun simctl boot "$device"
  xcrun simctl bootstatus "$device" -b
  launch_closed "$scratch/warm-up-closed.png"
  reduced_motion_observed "$output/warm-up-settings-2.json" || {
    echo "UIKit and SwiftUI did not both observe system Reduce Motion" >&2
    exit 1
  }
fi
touch "$open_command"
wait_for_marker 1 "$scratch/warm-up-open.png"
sleep 1
touch "$close_command"
wait_for_marker 2 "$scratch/warm-up-after.png"

launch_closed "$output/before.png"
if [[ "$motion" == reduced ]]; then
  reduced_motion_observed "$output/settings.json" || {
    echo "The recording launch did not observe system Reduce Motion in both UIKit and SwiftUI" >&2
    exit 1
  }
elif [[ -f "$settings" ]]; then
  cp "$settings" "$output/settings.json"
fi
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
sleep 2
kill -INT "$recording"
wait "$recording" || test "$?" -eq 130
recording=
wait_for_marker 2 "$output/closed.png"
if [[ -f "$layer_trace" ]]; then cp "$layer_trace" "$output/layer-trace.json"; fi
if [[ "$motion" == reduced ]]; then
  reduced_motion_observed "$output/settings-after.json" || {
    echo "System Reduce Motion was no longer observed after the recorded cycle" >&2
    exit 1
  }
fi
python3 "$swiftui/validation/report_nova_side_sheet_motion.py" "$output" --layout "$layout" --motion "$motion"
