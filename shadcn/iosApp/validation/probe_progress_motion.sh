#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."

output="$(mkdir -p "${1:?Pass the artifact directory}" && cd "$1" && pwd)"
work="$(mktemp -d)"
device=
recording=
cleanup() {
    if [[ -n "$recording" ]]; then
        kill -INT "$recording" 2>/dev/null || true
    fi
    if [[ -n "$device" ]]; then
        xcrun simctl delete "$device" || true
    fi
    rm -rf "$work"
}
trap cleanup EXIT

validation=shadcn/iosApp/validation
app="$work/ComposeFoundationAudit.app"
bundle=com.toutiaoyan.compose.foundation.audit
bash "$validation/build_ios_audit_app.sh" "$app"

device="$(xcrun simctl create 'Progress motion audit' com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro \
    com.apple.CoreSimulator.SimRuntime.iOS-26-2)"
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
xcrun simctl spawn "$device" defaults write com.apple.Accessibility ReduceMotionEnabled -bool NO
xcrun simctl install "$device" "$app"
documents="$(xcrun simctl get_app_container "$device" "$bundle" data)/Documents"
mkdir -p "$documents"
{ git rev-parse HEAD; xcodebuild -version; xcrun simctl list devices booted; } >"$output/environment.txt"
xcrun simctl launch "$device" "$bundle" --progress-motion

xcrun simctl io "$device" recordVideo --codec=h264 "$output/progress.mov" >"$output/recorder.log" 2>&1 &
recording=$!
for ((attempt = 0; attempt < 30; attempt++)); do
    if grep -q 'Recording started' "$output/recorder.log"; then break; fi
    kill -0 "$recording"
    sleep 1
done
grep -q 'Recording started' "$output/recorder.log"
sleep 1
touch "$documents/progress-start"
sleep 5
kill -INT "$recording"
wait "$recording" || test "$?" -eq 130
recording=

python3 "$validation/verify_progress_motion_ios.py" "$output/progress.mov" | tee "$output/result.json"
