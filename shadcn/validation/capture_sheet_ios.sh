#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
platform="${1:?Pass cmp-ios or swiftui-ios}"
output="${2:?Pass the output root}"
mode="${3:-}"
timing_audit="${SHEET_CAPTURE_TIMING_AUDIT:-0}"
if [[ -n "$mode" && "$mode" != --recording ]]; then
  echo "Unknown capture option: $mode" >&2
  exit 2
fi
if [[ "$timing_audit" != 0 && ( "$timing_audit" != 1 || "$platform" != swiftui-ios ) ]]; then
  echo 'SHEET_CAPTURE_TIMING_AUDIT=1 is available for SwiftUI iOS only.' >&2
  exit 2
fi
work="$(mktemp -d)"
device=
recording=
diagnostics="$output/$platform/sheet-open/recording.mov"
cleanup() {
  if [[ -n "$recording" ]]; then kill -INT "$recording" 2>/dev/null || true; fi
  if [[ -n "$device" ]]; then xcrun simctl delete "$device" || true; fi
  rm -rf "$work"
}
trap cleanup EXIT

case "$platform" in
  swiftui-ios)
    app="$work/ComposeFoundationAudit.app"
    bundle=com.toutiaoyan.compose.foundation.audit
    swiftui=shadcn/iosApp
    sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
    mkdir "$app"
    cp "$swiftui/validation/IOSAuditInfo.plist" "$app/Info.plist"
    xcrun --sdk iphonesimulator swiftc -sdk "$sdk" -parse-as-library -swift-version 6 \
      -target "$(uname -m)-apple-ios14.0-simulator" \
      "$swiftui"/Sources/ComposeFoundationSwiftUI/*.swift \
      "$swiftui"/validation/{AuditFixtures,IOSAuditApp}.swift -o "$app/ComposeFoundationAudit"
    ;;
  cmp-ios)
    xcodebuild -project app/iosApp/iosApp.xcodeproj -scheme iosApp -configuration Debug \
      -destination 'generic/platform=iOS Simulator' -derivedDataPath "$work/derived" CODE_SIGNING_ALLOWED=NO build
    app="$work/derived/Build/Products/Debug-iphonesimulator/ShadcnComposeCatalog.app"
    bundle="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Info.plist")"
    ;;
  *) echo "Unsupported iOS platform $platform" >&2; exit 2 ;;
esac
device="$(xcrun simctl create 'Sheet animation' com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro \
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

if [[ "$platform" == cmp-ios && "$mode" != --recording ]]; then
  read -r step_ms end_ms < <(python3 -c '
import json
case = json.load(open("shadcn/validation/animation-plan.json"))["cases"]["sheet-open"]
print(case["stepMs"], case["endMs"])
')
  xcrun simctl launch "$device" "$bundle" --sheet-animation-clock "$step_ms" "$end_ms"
  for ((attempt = 0; attempt < 90; attempt++)); do
    if [[ -f "$documents/sheet-clock-result" ]]; then break; fi
    sleep 1
  done
  if [[ ! -f "$documents/sheet-clock-result" ]]; then
    echo "The Compose iOS fixture did not finish the test-clock capture" >&2
    exit 1
  fi
  if [[ "$(cat "$documents/sheet-clock-result")" != PASS ]]; then
    cat "$documents/sheet-clock-result" >&2
    exit 1
  fi
  frames="$output/$platform/sheet-open/actual"
  mkdir -p "$frames"
  cp "$documents/sheet-clock-frames/"*.png "$frames/"
  exit 0
fi

record_sheet() {
  rm -f "$documents"/{warm-sheet,sheet-warmed,open-sheet}
  local launch_arguments=(--sheet-animation)
  if [[ "$timing_audit" == 1 ]]; then launch_arguments+=(--sheet-animation-timing-audit); fi
  xcrun simctl launch --terminate-running-process "$device" "$bundle" "${launch_arguments[@]}"
  ready=false
  for ((attempt = 0; attempt < 30; attempt++)); do
    xcrun simctl io "$device" screenshot "$work/ready.png" >/dev/null 2>&1
    if python3 - "$work/ready.png" <<'PY'
from PIL import Image
import sys

with Image.open(sys.argv[1]) as screenshot:
    red, green, blue = screenshot.convert("RGB").getpixel((24, 216))
sys.exit(0 if red > 180 and max(green, blue) < 80 else 1)
PY
    then
      ready=true
      break
    fi
    sleep 1
  done
  if [[ "$ready" != true ]]; then
    echo "The Sheet fixture did not render its readiness marker" >&2
    exit 1
  fi
  if [[ "$platform" == swiftui-ios ]]; then
    touch "$documents/warm-sheet"
    for ((attempt = 0; attempt < 60; attempt++)); do
      if [[ -f "$documents/sheet-warmed" ]]; then break; fi
      sleep 0.25
    done
    if [[ ! -f "$documents/sheet-warmed" ]]; then
      echo "The SwiftUI Sheet fixture did not finish its warm-up cycle" >&2
      exit 1
    fi
  fi
  rm -f "$work/sheet.mov"
  xcrun simctl io "$device" recordVideo --codec=h264 "$work/sheet.mov" >"$work/recording.log" 2>&1 &
  recording=$!
  for ((attempt = 0; attempt < 60; attempt++)); do
    if grep -q 'Recording started' "$work/recording.log"; then break; fi
    kill -0 "$recording"
    sleep 1
  done
  if ! grep -q 'Recording started' "$work/recording.log"; then
    cat "$work/recording.log"
    exit 1
  fi
  sleep 0.75
  touch "$documents/open-sheet"
  sleep 2
  kill -INT "$recording"
  wait "$recording" || test "$?" -eq 130
  recording=
  cat "$work/recording.log"
  mkdir -p "$(dirname "$diagnostics")"
  cp "$work/sheet.mov" "$diagnostics"
  ffprobe -v error -select_streams v:0 -show_entries stream=width,height,avg_frame_rate,duration "$diagnostics"
}

if [[ "$timing_audit" == 1 ]]; then
  measurements="$(dirname "$diagnostics")/timing.jsonl"
  mkdir -p "$(dirname "$measurements")"
  : > "$measurements"
  timing_status=0
  for trial in 1 2 3; do
    record_sheet
    video="${diagnostics%.mov}-timing-$trial.mov"
    mv "$diagnostics" "$video"
    python3 shadcn/validation/measure_sheet_capture_timing.py "$video" | tee -a "$measurements" || timing_status=1
  done
  exit "$timing_status"
fi

capture_attempts=3
if [[ "$platform" == swiftui-ios ]]; then capture_attempts=5; fi
for ((capture = 1; capture <= capture_attempts; capture++)); do
  record_sheet
  status=0
  python3 shadcn/validation/animation_baseline.py "$platform" sheet-open --capture-only \
    --video "$diagnostics" --trigger-marker 24 216 --crop-top 246 --output "$output" || status=$?
  if [[ "$status" != 75 || "$capture" == "$capture_attempts" ]]; then exit "$status"; fi
  printf 'Retrying incomplete simulator recording (%s/%s)\n' "$capture" "$capture_attempts"
  mv "$diagnostics" "${diagnostics%.mov}-retry-$capture.mov"
done
