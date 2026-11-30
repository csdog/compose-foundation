#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."

output="$(mkdir -p "${1:?pass the artifact directory}" && cd "$1" && pwd)"
kind="${2:-dialog}"
case "$kind" in dialog|alert|both|dialog-repeat|dialog-reduced|dialog-reversal) ;; *) echo "Use dialog, alert, both, dialog-repeat, dialog-reduced, or dialog-reversal" >&2; exit 2;; esac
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
if [[ "$kind" == dialog-reduced ]]; then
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
  rm -f "$documents"/{open-modal,close-modal,warm-modal,reverse-modal,modal-warmed,modal-trace.json,modal-reversal.json}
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
  if [[ "$kind" == dialog-reversal ]]; then
    touch "$documents/reverse-modal"
    for attempt in {1..60}; do
      if [[ -f "$documents/modal-reversal.json" ]]; then break; fi
      sleep 0.25
    done
    if [[ -f "$documents/modal-reversal.json" ]]; then
      cp "$documents/modal-reversal.json" "$destination/"
    fi
    xcrun simctl io "$device" screenshot "$destination/after-reversal.png"
    kill -INT "$recording"
    wait "$recording" || test "$?" -eq 130
    recording=
    python3 - "$destination/modal-reversal.json" <<'PYTHON'
import json
from pathlib import Path
import sys

events = json.loads(Path(sys.argv[1]).read_text())
expected = ["opened", "interruptedClose", "reopened", "finalClose", "dismissed"]
if [event["name"] for event in events] != expected:
    raise SystemExit(f"Interrupted close must not call onDismiss: {events}")
interruption_ms = (events[2]["seconds"] - events[1]["seconds"]) * 1000
if not 25 <= interruption_ms < 100:
    raise SystemExit(f"Reopen must interrupt the 100 ms close, got {interruption_ms:.1f} ms")
print(f"PASS: Reopened after {interruption_ms:.1f} ms and received one final onDismiss")
PYTHON
    return
  fi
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
  dialog-reversal) record_cycle dialog ;;
  alert) record_cycle alert ;;
  both) record_cycle dialog; record_cycle alert ;;
  dialog-repeat) record_cycle dialog; record_cycle dialog dialog-repeat ;;
  dialog-reduced)
    record_cycle dialog
    python3 - "$output/dialog/modal-trace.json" <<'PYTHON'
import json
from pathlib import Path
import sys

trace = json.loads(Path(sys.argv[1]).read_text())
if trace.get("reduceMotion") is not True or trace.get("uiKitReduceMotion") is not True:
    raise SystemExit(f"UIKit and SwiftUI did not both observe system Reduce Motion: {trace}")
print("UIKit and SwiftUI both observed system Reduce Motion")
PYTHON
    ;;
esac
