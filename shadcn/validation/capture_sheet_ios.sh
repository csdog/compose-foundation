#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
platform="${1:?Pass cmp-ios or swiftui-ios}"
output="${2:?Pass the output root}"
work="$(mktemp -d)"
device=
recording=
companion=
diagnostics="$output/$platform/sheet-open/recording.mov"
cleanup() {
  if [[ -n "$recording" ]]; then kill -INT "$recording" 2>/dev/null || true; fi
  if [[ -n "$companion" ]]; then kill "$companion" 2>/dev/null || true; fi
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
backend=simctl

record_sheet() {
  local video="$work/sheet.mov"
  rm -f "$documents"/{warm-sheet,sheet-warmed,open-sheet}
  xcrun simctl launch --terminate-running-process "$device" "$bundle" --sheet-animation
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
  if [[ "$backend" == idb ]]; then video="$work/sheet.mp4"; fi
  rm -f "$video"
  if [[ "$backend" == idb ]]; then
    "${IDB_CLIENT:?}" --companion 127.0.0.1:10882 video --fps 60 "$video" >"$work/recording.log" 2>&1 &
  else
    xcrun simctl io "$device" recordVideo --codec=h264 "$video" >"$work/recording.log" 2>&1 &
  fi
  recording=$!
  ready=false
  for ((attempt = 0; attempt < 80; attempt++)); do
    if [[ "$backend" == idb && -s "$video" ]] ||
       { [[ "$backend" == simctl ]] && grep -q 'Recording started' "$work/recording.log"; }; then
      ready=true
      break
    fi
    if ! kill -0 "$recording"; then break; fi
    sleep 0.25
  done
  if [[ "$ready" != true ]]; then
    cat "$work/recording.log"
    echo "$backend recorder did not deliver an initial frame" >&2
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
  cp "$video" "$diagnostics"
  ffprobe -v error -select_streams v:0 -show_entries stream=width,height,avg_frame_rate,duration "$diagnostics"
}

if [[ "${SHEET_RECORDER_DIAGNOSTIC:-}" == true ]]; then
  diagnostic_root="$output"
  for backend in simctl idb; do
    output="$diagnostic_root/$backend"
    diagnostics="$output/$platform/sheet-open/recording.mov"
    if [[ "$backend" == idb ]]; then
      diagnostics="${diagnostics%.mov}.mp4"
      "${IDB_COMPANION:?}" --udid "$device" --grpc-port 10882 >"$diagnostic_root/companion.log" 2>&1 &
      companion=$!
      for ((attempt = 0; attempt < 60; attempt++)); do
        if nc -z 127.0.0.1 10882; then break; fi
        kill -0 "$companion"
        sleep 0.25
      done
      nc -z 127.0.0.1 10882
    fi
    record_sheet
    status=0
    python3 shadcn/validation/animation_baseline.py "$platform" sheet-open --capture-only \
      --video "$diagnostics" --trigger-marker 24 216 --crop-top 246 --output "$output" || status=$?
    printf '%s extraction exit status %s\n' "$backend" "$status"
  done
  exit 0
fi

for ((capture = 1; capture <= 3; capture++)); do
  record_sheet
  status=0
  python3 shadcn/validation/animation_baseline.py "$platform" sheet-open --capture-only \
    --video "$diagnostics" --trigger-marker 24 216 --crop-top 246 --output "$output" || status=$?
  if [[ "$status" != 75 || "$capture" == 3 ]]; then exit "$status"; fi
  printf 'Retrying incomplete simulator sampling (%s/3)
' "$capture"
  mv "$diagnostics" "${diagnostics%.mov}-retry-$capture.mov"
done
