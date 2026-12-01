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
bundle=com.toutiaoyan.compose.foundation.audit
app="$scratch/ComposeFoundationAudit.app"
mkdir "$app"
cp "$swiftui/validation/IOSAuditInfo.plist" "$app/Info.plist"
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
xcrun --sdk iphonesimulator swiftc -sdk "$sdk" -parse-as-library -swift-version 6 \
  -target "$(uname -m)-apple-ios14.0-simulator" \
  "$swiftui"/Sources/ComposeFoundationSwiftUI/*.swift \
  "$swiftui/validation/IOSNovaAlertDialogReversalAudit.swift" -o "$app/ComposeFoundationAudit"
device="$(xcrun simctl create 'Nova Alert Dialog Reversal' com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro \
  com.apple.CoreSimulator.SimRuntime.iOS-26-2)"
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
xcrun simctl ui "$device" appearance light
xcrun simctl install "$device" "$app"
documents="$(xcrun simctl get_app_container "$device" "$bundle" data)/Documents"
mkdir -p "$documents"
{
  git rev-parse HEAD
  git rev-parse "HEAD:$swiftui/Sources/ComposeFoundationSwiftUI/FoundationAlertDialog.swift"
  xcodebuild -version
  xcrun simctl list devices booted
} >"$output/environment.txt"

wait_for_file() {
  local file="$1" attempt
  for attempt in {1..60}; do
    if [[ -f "$file" ]]; then return 0; fi
    sleep 0.2
  done
  echo "Missing Alert Dialog audit output: $file" >&2
  return 1
}

wait_for_marker() {
  local stage="$1" png="$2" attempt
  for attempt in {1..30}; do
    if xcrun simctl io "$device" screenshot "$png" >/dev/null 2>&1 &&
      python3 "$swiftui/validation/report_nova_alert_dialog_reversal.py" "$output" --marker "$stage" "$png"; then
      return 0
    fi
    sleep 0.2
  done
  echo "The simulator did not render Alert Dialog marker $stage" >&2
  return 1
}

xcrun simctl launch "$device" "$bundle"
wait_for_file "$documents/warmed"
wait_for_marker before "$output/before.png"
xcrun simctl io "$device" recordVideo --codec=h264 "$output/recording.mov" >"$output/recording.log" 2>&1 &
recording=$!
for attempt in {1..30}; do
  if grep -q 'Recording started' "$output/recording.log"; then break; fi
  kill -0 "$recording"
  sleep 0.25
done
grep -q 'Recording started' "$output/recording.log"
sleep 0.5
touch "$documents/open"
wait_for_marker open "$output/opened.png"
sleep 0.4
xcrun simctl io "$device" screenshot "$output/opened.png"
touch "$documents/reverse"
wait_for_marker reopen "$output/reopened.png"
sleep 0.4
xcrun simctl io "$device" screenshot "$output/reopened.png"
touch "$documents/close"
wait_for_file "$documents/trace.json"
wait_for_marker final-close "$output/closed.png"
kill -INT "$recording"
wait "$recording" || test "$?" -eq 130
recording=
cp "$documents/trace.json" "$output/"
python3 "$swiftui/validation/report_nova_alert_dialog_reversal.py" "$output"
