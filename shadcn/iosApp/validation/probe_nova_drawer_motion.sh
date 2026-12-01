#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."

output="$(mkdir -p "${1:?pass an artifact directory}" && cd "$1" && pwd)"
device="${2:?pass a booted iPhone 17 Pro (iOS 26.2) UDID}"
companion_binary="${3:?pass the pinned idb_companion executable}"
scope="${4:-all}"
case "$scope" in
  all|lifecycle|release) ;;
  *) echo "Expected all, lifecycle, or release, got $scope" >&2; exit 2 ;;
esac
scratch="$(mktemp -d)"
port=10882
server=''

stop_companion() {
  if [[ -n "$server" ]]; then
    kill "$server" 2>/dev/null || true
    wait "$server" 2>/dev/null || true
    server=''
  fi
}

cleanup() {
  stop_companion
  rm -rf "$scratch"
}
trap cleanup EXIT

start_companion() {
  "$companion_binary" --udid "$device" --grpc-port "$port" >"$1" 2>&1 &
  server=$!
  for _ in {1..30}; do
    if nc -z 127.0.0.1 "$port"; then return; fi
    kill -0 "$server"
    sleep 1
  done
  nc -z 127.0.0.1 "$port"
}

swiftui=shadcn/iosApp
app="$scratch/ComposeFoundationAudit.app"
bundle=com.toutiaoyan.compose.foundation.audit
mkdir "$app"
cp "$swiftui/validation/IOSAuditInfo.plist" "$app/Info.plist"
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
xcrun --sdk iphonesimulator swiftc -sdk "$sdk" -parse-as-library -swift-version 6 \
  -target "$(uname -m)-apple-ios14.0-simulator" \
  "$swiftui"/Sources/ComposeFoundationSwiftUI/*.swift \
  "$swiftui/validation/IOSNovaDrawerMotionAudit.swift" -o "$app/ComposeFoundationAudit"
xcrun simctl install "$device" "$app"
{ git rev-parse HEAD; xcodebuild -version; xcrun simctl list devices booted; } >"$output/environment.txt"

failed=0
run_case() {
  local scenario="$1"
  mkdir -p "$output/$scenario"
  python3 "$swiftui/validation/probe_nova_drawer_motion.py" "$output/$scenario" \
    --device "$device" --companion "127.0.0.1:$port" --case "$scenario" || failed=1
}

xcrun simctl ui "$device" appearance dark
start_companion "$output/companion-motion.log"
if [[ "$scope" == release ]]; then
  run_case release-slow
  run_case release-fast
  (( failed == 0 )) || exit "$failed"
  python3 - "$output" <<'PY'
import json
import sys
from pathlib import Path

root = Path(sys.argv[1])
slow, fast = [json.loads((root / case / f"drawer-{case}.json").read_text())
              for case in ("release-slow", "release-fast")]
assert abs(slow["gesture"]["travel_pt"] - fast["gesture"]["travel_pt"]) <= 4, "Swipe travel differs"
assert fast["gesture"]["estimated_release_velocity_pt_s"] > slow["gesture"]["estimated_release_velocity_pt_s"], (
    "The fast swipe did not have a higher estimated release velocity"
)
slow_min, slow_max = slow["exit_bracket_ms"]
fast_min, fast_max = fast["exit_bracket_ms"]
assert fast_max < slow_min, f"Inconclusive exit timings: fast {fast_min}–{fast_max} ms, slow {slow_min}–{slow_max} ms"
print(f"PASS: faster swipe exited in {fast_min}–{fast_max} ms, slower swipe in {slow_min}–{slow_max} ms")
PY
  exit
fi
if [[ "$scope" == all ]]; then
  run_case dark-gesture
fi
run_case reversal
stop_companion

# The system accessibility setting takes effect across a reboot. The installed app is reused.
xcrun simctl spawn "$device" defaults write com.apple.Accessibility ReduceMotionEnabled -bool YES
xcrun simctl shutdown "$device"
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
xcrun simctl ui "$device" appearance dark
start_companion "$output/companion-reduced.log"
run_case reduced
exit "$failed"
