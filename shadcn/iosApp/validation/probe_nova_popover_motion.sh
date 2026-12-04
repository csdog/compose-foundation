#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."

output="$(mkdir -p "${1:?pass the artifact directory}" && cd "$1" && pwd)"
scratch="$(mktemp -d)"
device=
recording=
stop_recording() {
  if [[ -n "$recording" ]]; then
    kill -INT "$recording" 2>/dev/null || true
    wait "$recording" || true
    recording=
  fi
}
cleanup() {
  stop_recording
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
  "$swiftui/validation/IOSNovaPopoverMotionAudit.swift" -o "$app/ComposeFoundationAudit"
device="$(xcrun simctl create 'Nova Popover Motion' com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro \
  com.apple.CoreSimulator.SimRuntime.iOS-26-2)"
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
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
  echo "The simulator did not render Popover marker channel $channel" >&2
  return 1
}

record_cycle() (
  local scenario="$1" destination="$output/$2" attempt
  local args=("--popover-$scenario")
  if [[ "$scenario" == normal ]]; then args+=(--popover-warmed); fi
  trap stop_recording EXIT
  mkdir "$destination" || exit 1
  rm -f "$documents"/{open-popover,close-popover,popover-open-ready,popover-warm-ready,popover-trace.json} || exit 1
  xcrun simctl launch --terminate-running-process "$device" "$bundle" "${args[@]}" || exit 1
  if [[ "$scenario" == normal ]]; then
    for attempt in {1..40}; do
      [[ ! -s "$documents/popover-warm-ready" ]] || break
      sleep 0.25
    done
    if [[ ! -s "$documents/popover-warm-ready" ]]; then
      echo "The audit app did not complete its warm-up dismissal" >&2
      exit 1
    fi
    cp "$documents/popover-warm-ready" "$destination/" || exit 1
  fi
  wait_for_marker 0 "$destination/before.png" || exit 1
  xcrun simctl io "$device" recordVideo --codec=h264 "$destination/recording.mov" >"$destination/recording.log" 2>&1 &
  recording=$!
  for attempt in {1..30}; do
    if grep -q 'Recording started' "$destination/recording.log"; then break; fi
    kill -0 "$recording" || exit 1
    sleep 0.25
  done
  grep -q 'Recording started' "$destination/recording.log" || exit 1
  sleep 0.75
  printf '%s Request opening\n' "$(date -u '+%FT%TZ')"
  touch "$documents/open-popover" || exit 1
  for attempt in {1..120}; do
    [[ ! -s "$documents/popover-open-ready" ]] || break
    sleep 0.25
  done
  if [[ ! -s "$documents/popover-open-ready" ]]; then
    echo "The audit app did not report an open key window" >&2
    exit 1
  fi
  sleep 0.75
  printf '%s Request closing\n' "$(date -u '+%FT%TZ')"
  touch "$documents/close-popover" || exit 1
  for attempt in {1..160}; do
    if [[ -s "$documents/popover-trace.json" ]]; then break; fi
    sleep 0.25
  done
  cp "$documents/popover-trace.json" "$destination/" || exit 1
  stop_recording
  wait_for_marker 2 "$destination/closed.png" || exit 1

  python3 - "$destination/popover-trace.json" "$scenario" <<'PYTHON' || exit 1
import json
import sys
from pathlib import Path

trace = json.loads(Path(sys.argv[1]).read_text())
assert trace["opened"] < trace["closed"] < trace["didDismiss"], trace
assert trace["dismissals"] == 1 and trace["returnedKey"], trace
assert trace["firstOverlay"], trace
if sys.argv[2] == "reversal":
    interval = (trace["reopened"] - trace["interruptedClose"]) * 1000
    assert 0 < interval < 100, trace
    assert trace["firstOverlay"] == trace["reopenedOverlay"], trace
    print(f"PASS: reopened the same overlay after {interval:.1f} ms")
else:
    assert trace["warmupCompleted"] < trace["opened"], trace
print("PASS: final Popover close returned the key window and invoked onDismiss once")
PYTHON
  if [[ "$scenario" == normal ]]; then
    python3 "$swiftui/validation/report_nova_popover_motion.py" "$destination"
  fi
)

record_normal_cycle() {
  local destination status
  for destination in normal normal-2 normal-3; do
    if record_cycle normal "$destination"; then
      return 0
    else
      status=$?
    fi
    # The report reserves 75 for incomplete frame sampling. Native assertion failures exit 1.
    if [[ "$status" != 75 ]]; then
      return "$status"
    fi
    echo "Inconclusive frame sampling in $destination"
  done
  return "$status"
}

failed=0
record_normal_cycle || failed=1
record_cycle reversal reversal || failed=1
exit "$failed"
