#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
platform="${1:?Pass cmp-ios or swiftui-ios}"
output="${2:?Pass the output root}"
mode="${3:-}"
if [[ -n "$mode" && "$mode" != --recording ]]; then
  echo "Unknown capture option: $mode" >&2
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

save_readiness_diagnostics() {
  [[ "$platform" == swiftui-ios ]] || return 0
  local directory="${diagnostics%/*}" pid process
  mkdir -p "$directory" || return
  if [[ -f "$work/readiness-last.png" ]]; then
    cp "$work/readiness-last.png" "$directory/readiness-last.png"
  fi
  pid="$(awk -v bundle="$bundle:" '$1 == bundle && $2 ~ /^[0-9]+$/ { print $2 }' "$work/readiness-launch.log")"
  {
    if [[ "$pid" =~ ^[0-9]+$ ]]; then
      printf 'Audit launch PID: %s\n' "$pid"
      process="$(ps -ww -p "$pid" -o comm= 2>/dev/null || true)"
      if [[ "${process##*/}" == ComposeFoundationAudit ]]; then
        echo 'The audit executable is still present at this PID.'
      else
        echo 'The audit executable was not found at this PID.'
      fi
    else
      echo 'The simulator did not report an audit PID.'
    fi
    if [[ -s "$work/readiness.stderr" ]]; then
      echo 'Latest simulator screenshot stderr (up to 2048 bytes):'
      tail -c 2048 "$work/readiness.stderr"
    fi
  } > "$directory/readiness-process.txt"
}

record_sheet() {
  local screenshot_status
  rm -f "$documents"/{warm-sheet,sheet-warmed,open-sheet}
  rm -f "$work/readiness-last.png"
  xcrun simctl launch --terminate-running-process "$device" "$bundle" --sheet-animation | tee "$work/readiness-launch.log"
  ready=false
  for ((attempt = 0; attempt < 30; attempt++)); do
    xcrun simctl io "$device" screenshot "$work/ready.png" >/dev/null 2>"$work/readiness.stderr" || {
      screenshot_status=$?
      save_readiness_diagnostics || true
      return "$screenshot_status"
    }
    if python3 - "$work/ready.png" "$work/readiness-last.png" <<'PY'
from pathlib import Path
from PIL import Image
import sys

with Image.open(sys.argv[1]) as screenshot:
    red, green, blue = screenshot.convert("RGB").getpixel((24, 216))
if red > 180 and max(green, blue) < 80:
    sys.exit(0)
# Keep this decoded frame even if the next simulator screenshot is missing or corrupt.
Path(sys.argv[1]).replace(sys.argv[2])
sys.exit(1)
PY
    then
      ready=true
      break
    fi
    sleep 1
  done
  if [[ "$ready" != true ]]; then
    save_readiness_diagnostics || true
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
