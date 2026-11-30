#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."

output="$(mkdir -p "${1:?pass the artifact directory}" && cd "$1" && pwd)"
kind="${2:-dialog}"
case "$kind" in dialog|alert|both|dialog-repeat|alert-reduced) ;; *) echo "Use dialog, alert, both, dialog-repeat, or alert-reduced" >&2; exit 2;; esac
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
bundle=com.toutiaoyan.compose.foundation.audit
app="$scratch/ComposeFoundationAudit.app"
mkdir "$app"
cp "$swiftui/validation/IOSAuditInfo.plist" "$app/Info.plist"
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
xcrun --sdk iphonesimulator swiftc -sdk "$sdk" -parse-as-library -swift-version 6 \
  -target "$(uname -m)-apple-ios14.0-simulator" \
  "$swiftui"/Sources/ComposeFoundationSwiftUI/*.swift \
  "$swiftui/validation/IOSNovaModalMotionAudit.swift" -o "$app/ComposeFoundationAudit"
device="$(xcrun simctl create 'Nova Centered Modal Motion' com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro \
  com.apple.CoreSimulator.SimRuntime.iOS-26-2)"
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
if [[ "$kind" == alert-reduced ]]; then
  xcrun simctl spawn "$device" defaults write com.apple.Accessibility ReduceMotionEnabled -bool YES
  xcrun simctl shutdown "$device"
  xcrun simctl boot "$device"
  xcrun simctl bootstatus "$device" -b
fi
xcrun simctl ui "$device" appearance light
xcrun simctl install "$device" "$app"
documents="$(xcrun simctl get_app_container "$device" "$bundle" data)/Documents"
mkdir -p "$documents"
{ git rev-parse HEAD; xcodebuild -version; xcrun simctl list devices booted; } >"$output/environment.txt"

wait_for_marker() {
  local channel="$1" screenshot="$2" attempt
  for attempt in {1..30}; do
    if xcrun simctl io "$device" screenshot "$screenshot" >/dev/null 2>&1 &&
      python3 - "$screenshot" "$channel" <<'PYTHON'
import sys
from PIL import Image

with Image.open(sys.argv[1]) as image:
    colors = image.convert("RGB").getpixel((24, 216))
channel = int(sys.argv[2])
sys.exit(0 if colors[channel] > 180 and max(c for i, c in enumerate(colors) if i != channel) < 80 else 1)
PYTHON
    then return 0
    fi
    sleep 0.25
  done
  echo "The simulator did not render modal marker channel $channel" >&2
  return 1
}

record_cycle() {
  local scenario="$1" destination="$output/${2:-$1}" attempt
  mkdir -p "$destination"
  rm -f "$documents"/{open-modal,close-modal,warm-modal,modal-warmed,modal-trace.json}
  xcrun simctl launch --terminate-running-process "$device" "$bundle" "--$scenario"
  wait_for_marker 0 "$destination/before.png"
  touch "$documents/warm-modal"
  for attempt in {1..60}; do
    if [[ -f "$documents/modal-warmed" ]]; then break; fi
    sleep 0.25
  done
  if [[ ! -f "$documents/modal-warmed" ]]; then
    echo "The modal did not finish its warm-up cycle" >&2
    return 1
  fi
  wait_for_marker 0 "$destination/before.png"
  xcrun simctl io "$device" recordVideo --codec=h264 "$destination/recording.mov" >"$destination/recording.log" 2>&1 &
  recording=$!
  for attempt in {1..30}; do
    if grep -q 'Recording started' "$destination/recording.log"; then break; fi
    kill -0 "$recording"
    sleep 0.25
  done
  grep -q 'Recording started' "$destination/recording.log"
  sleep 0.75
  touch "$documents/open-modal"
  sleep 0.75
  wait_for_marker 1 "$destination/opened.png"
  touch "$documents/close-modal"
  # Prove that the close trigger reached the display before stopping the recording.
  wait_for_marker 2 "$destination/closed.png"
  sleep 0.9
  xcrun simctl io "$device" screenshot "$destination/closed.png"
  kill -INT "$recording"
  wait "$recording" || test "$?" -eq 130
  recording=
  cp "$documents/modal-trace.json" "$destination/"
  python3 "$swiftui/validation/report_nova_modal_motion.py" "$destination"
}

case "$kind" in
  dialog) record_cycle dialog ;;
  alert) record_cycle alert ;;
  alert-reduced)
    record_cycle alert
    python3 - "$output/alert/motion.json" <<'PYTHON'
import json
from pathlib import Path
import sys

result = json.loads(Path(sys.argv[1]).read_text())
trace = result["native_binding_trace"]
if trace.get("reduceMotion") is not True or trace.get("uiKitReduceMotion") is not True:
    raise SystemExit(f"UIKit and SwiftUI must both observe system Reduce Motion: {trace}")
for frame in [*result["opening"], *result["closing"]]:
    scale = frame["card_x_scale"]
    opacity = frame["backdrop_opacity_relative_to_open"]
    if (scale is not None and abs(scale - 1) > 0.02) or 0.05 < opacity < 0.95:
        raise SystemExit(f"Found a sampled intermediate scale or fade: {frame}")
if not result["panel_swatch_absent_after_close"]:
    raise SystemExit("The final frame must remove the panel")
print("PASS: UIKit and SwiftUI observed system Reduce Motion with no sampled intermediate scale or fade")
PYTHON
    ;;
  both) record_cycle dialog; record_cycle alert ;;
  dialog-repeat) record_cycle dialog; record_cycle dialog dialog-repeat ;;
esac
